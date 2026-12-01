# Session notes — 2026-11-28: coreboot flash + payload rebuild SUCCESS

The second flash (rebuilt LinuxBoot payload) succeeded. The Duet 11 now boots
coreboot → LinuxBoot (u-root) → kexec → Debian from the eMMC, with display,
storage, GPU, and the preserved VPD calibration all working.

## 1. Why the first payload was silent

The first `coreboot.rom` (flashed 2026-11-27) used the LinuxBoot payload built
with all Kconfig defaults, which is wrong for MediaTek:

- kernel 6.3 (predates MT8188 clock support),
- generic `arm64/defconfig` (no `SERIAL_8250_MT6577`, no `COMMON_CLK_MT8188`),
- `empty.dts` (72-byte FDT stub — no UART/MMC/clocks),
- empty command line (no console).

Result: the payload kernel booted silently (no console) and never reached kexec.

## 2. The fix — rebuild the payload against Kopeć's changes

- Cherry-picked coreboot gerrit **95858** ("Generate the FIT image source") and
  **95859** ("Build devicetrees from the kernel source"). Commit `7c151a46b4`.
  (These are still `NEW` upstream, not merged.)
- Fetched gerrit **95860**'s kernel config →
  `payloads/external/LinuxBoot/arm64/defconfig-mediatek`.
- Reconfigured coreboot `.config`:
  ```
  LINUXBOOT_KERNEL_VERSION=7.3.6
  LINUXBOOT_KERNEL_CONFIGFILE=arm64/defconfig-mediatek
  LINUXBOOT_KERNEL_DTBS="mediatek/mt8188-geralt-ciri-sku0.dtb"
  LINUX_COMMAND_LINE="console=ttyS0,115200 earlycon"
  ```
- Stale u-root binary segfaulted in cb-root (corrupted by an earlier bulk sed);
  fixed by `rm`-ing it and letting the build regenerate it with cb-root's `go`.
- Rebuilt in **cb-root** (rootful Debian): `make -j16`.
- **Re-injected `RO_VPD` calibration** into the fresh ROM (a plain `make` does
  NOT preserve it) — read-back verified byte-identical to stock (`e76f89cb…`).

Final ROM: `coreboot/build/coreboot.rom`
`sha256 1ca4341ba928ece565446cfbc835e7e9c5618a9c83dc5c48557d8f6cfe26b789`

## 3. Boot chain — verified end to end (serial log)

u-root menu → "01. Debian" (default) → kexec:

```
Kernel:  /boot/Image-7.3.0-rc4-gb8f841230b16
Initrd:  /boot/initrd.img-7.3.0-rc4-gb8f841230b16
DTB:     /boot/dtb-7.3.0-rc4-gb8f841230b16/mt8188-geralt-ciri-sku0.dtb
Cmdline: root=LABEL=rootpart rootwait rw earlycon net.ifnames=0 ipv6.disable=1 noresume fsck.fix=yes fsck.repair=yes fbcon=rotate:3 console=ttyS0,115200
```

Working (from the system-kernel serial log):

- **eMMC**: `mmcblk0` HS400 Enhanced strobe, root mounted r/w on `mmcblk0p1`
- **Display**: `mediatek-drm` bound all components + DSI, `fb0` created,
  fbcon at 240×75 = 1920×1200 **landscape** (so `fbcon=rotate:3` works)
- **GPU**: `panfrost 1.6.0` (Mali-G57)
- **TPM**: `cr50_i2c … ti50 DT TPM 2.0`
- **Audio**: max98390 amps + rt5682s codec + SOF ADSP probed
- **VPD**: `ciri-speaker-calibration` service finished (calibration applied)
- **systemd**: reaches `graphical.target`; getty + ssh up; `ciri login:` prompt

## 4. Open issues

- **WiFi regression** (see TODO.md): `wlan0` absent in the coreboot-booted
  eMMC image. Worked in the depthcharge-booted USB image. `mtk-pcie-gen3
  112f0000.pcie` logs `PCIe link down … error -110` — likely the MT7921's PCIe
  link/power sequencing differs in the coreboot boot path.
- **Initramfs "invalid magic"** warning at kexec — boot still succeeds and the
  initramfs scripts run, but verify the touchscreen firmware (himax) loaded.
- **`scp_c0.img` missing** — video-decode SCP firmware (ChromeOS blob) not
  installed yet.
- **`regulatory.db` malformed** — benign cfg80211 warning.
- **`dsm_param.bin` missing** — amp DSM; the VPD service applies calibration
  via a different path, so likely benign.
- **`112f0000.pcie` link down** — possibly just the empty M.2 NVMe slot.

## 5. Reproducibility (quick reference)

```sh
# in cb-root:
cd ~/Developer/lenovo-duet11/coreboot
make -j16                                   # rebuild coreboot.rom
# re-inject VPD (ALWAYS after a fresh make):
cd ~/Developer/lenovo-duet11
bin/cbfstool backups/stock.rom read -r RO_VPD -f /tmp/ro-vpd.bin
bin/cbfstool coreboot/build/coreboot.rom write -r RO_VPD -f /tmp/ro-vpd.bin
# flash (host, not container):
./bin/flashrom -p raiden_debug_spi:target=AP -w coreboot/build/coreboot.rom
```

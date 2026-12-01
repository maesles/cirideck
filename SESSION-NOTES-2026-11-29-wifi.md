# Session notes — 2026-11-29: WiFi bring-up — RESOLVED

Device boots coreboot → LinuxBoot → kexec → Debian. **WiFi (`wlan0`) is now working.**

## The actual root cause

The system kernel was getting the **wrong device tree**. The boot chain is:

```
coreboot → LinuxBoot payload kernel (7.3.6, SPI flash) → u-root → kexec_file_load → Debian
```

`kexec_file_load` on arm64 **reuses the current (payload) kernel's FDT** (`/sys/firmware/fdt`),
ignoring the dtb u-root loaded from `/boot`. So the system kernel runs with the **payload's dtb**,
built from mainline 7.3.6.

That dtb is missing the WiFi power nodes — commit `e29e68bc2e14`
("arm64: dts: mediatek: mt8188-geralt: Add WiFi/BT as M.2 E-key slot") lives in the `ciri-full`
branch (7.3.0-rc4), **not** mainline 7.3.6. Without `wlan_pmu` (gpio 145) + `wifi-bt-connector`
(pwrseq), the kernel never drives `MT7921_PMU_EN_1V8` high, so the MT7921 stays unpowered →
`PCIe link down, LTSSM detect.quiet`, probe `-110`.

This is why WiFi worked in the depthcharge/USB boot (which passed the full kpart dtb) but not the
coreboot boot.

## The fix (two parts)

1. **Patch the payload dtb** — add the WiFi/BT nodes to the 7.3.6 payload source's
   `mt8188-geralt.dtsi` (same change as `e29e68bc2e14`). Now the dtb reused by `kexec_file_load`
   contains `wlan_pmu`, `wifi-bt-connector`, `pcie_ep`/`usb2_ep`, `m2_e_key_kill_pins`,
   `wlan_pmu_en`, and drops `regulator-always-on` from `pp3300_wlan`.
   → `patches/0001-mt8188-geralt-wifi-bt-m2-e-key.patch`

2. **System kernel config `=y`** (`scripts/build-kernel.sh`) so the power-on chain is present at
   boot:
   ```
   CONFIG_PCIE_MEDIATEK_GEN3=y
   CONFIG_PHY_MTK_PCIE=y
   CONFIG_POWER_SEQUENCING_PCIE_M2=y
   ```

With both in place, `kexec_file_load` hands the system kernel a dtb that has the WiFi power
sequencing, and the built-in `pwrseq-pcie-m2` drives gpio-145 → MT7921 powers → link up → `wlan0`.

## Dead ends (tried, reverted)

- **coreboot `chromeos.c` pin 145 = 1** (earlier session): reflashed, still broken. Kernel pinctrl +
  `wlan_pmu` regulator-fixed re-drive the pin; the fix has to be in the DT, not coreboot.
- **`pwrseq` `=y` alone**: drivers built-in, but the dtb still didn't describe them → no change.
- **u-root `kexec_load` + `/boot` dtb**: passes the right dtb, but `/boot` dtb lacks the
  bootloader-injected `/firmware/coreboot` node + memory → system kernel hangs with no RAM.
  (Also hit `kexec_load`'s "not enough space: 0x2ba0000" because it builds the memory map from the
  dtb, whose `memory` node is `reg = <0 0x40000000 0 0>` — a placeholder filled by coreboot.)
  Reverted.

## Two harmless robustness fixes (kept, uncommitted)

- `coreboot/src/lib/fit_payload.c`: `unpack_fdt()` now copies an uncompressed FDT into a
  `malloc`'d (8-byte-aligned) buffer before `fdt_unflatten()`. mkimage only 4-byte-aligns inline
  FIT image data, which bit us when the initramfs size changed and the FDT landed at `%8 = 4`
  (`FDT blob is not 8-byte aligned!` / `Payload not loaded`).
- `coreboot/payloads/external/LinuxBoot/mkits.sh`: added `alignment = <8>` to the `fdt-$i` node
  (mkimage ignores it for inline data, but it's correct per the FIT spec).

Both are in `patches/coreboot-local-changes.patch` (alongside the earlier `chromeos.c` pin-145 and
payload `defconfig` changes).

## Persistence (IMPORTANT)

The payload dtb patch and the vendored u-root live under
`coreboot/payloads/external/LinuxBoot/build/`, which is git-ignored and wiped by `make clean` /
`distclean`. Saved for re-application:

| File | What |
|---|---|
| `patches/0001-mt8188-geralt-wifi-bt-m2-e-key.patch` | WiFi/BT dtb patch (from `git format-patch e29e68bc2e14`) |
| `patches/coreboot-local-changes.patch` | coreboot tracked diffs (`fit_payload.c`, `mkits.sh`, `chromeos.c`, `defconfig`) |
| `patches/defconfig-mediatek.orig` | payload kernel defconfig (untracked) |
| `patches/linuxboot.fmd.orig` | custom flash map (untracked) |

## Reproducible rebuild (payload + coreboot + flash)

```sh
# in cb-root:
cd ~/Developer/lenovo-duet11/coreboot/payloads/external/LinuxBoot
rm -f build/Image build/Image.its build/initramfs build/initramfs_u-root.cpio \
      build/dtbs/stamp build/dtbs/*.dtb
make
cd ~/Developer/lenovo-duet11/coreboot
make -j16
# re-inject VPD:
cd ~/Developer/lenovo-duet11
bin/cbfstool backups/stock.rom read -r RO_VPD -f /tmp/ro-vpd.bin
bin/cbfstool coreboot/build/coreboot.rom write -r RO_VPD -f /tmp/ro-vpd.bin
# flash:
./bin/flashrom -p raiden_debug_spi:target=AP -w coreboot/build/coreboot.rom
```

(`rm build/dtbs/stamp` is what forces the dtb to rebuild from the patched source. Do **not** run
`make clean` — it deletes `build/kernel-7_3_6` and the DT patch.)

## Pin map (quick reference)

12 = `EN_PP3300_WLAN_X` · 13 = `WIFI_KILL_1V8_L` · 14 = `BT_KILL_1V8_L` ·
47 = `PCIE_WAKE_1V8_ODL` · 48 = `PCIE_RST_1V8_L` · 49 = `PCIE_CLKREQ_1V8_ODL` ·
145 = `MT7921_PMU_EN_1V8`.

## Kernel as a Debian .deb (in-place update via dpkg/apt)

Instead of the USB-stick scripts, build the kernel as a Debian package and
`dpkg -i` it on the device:

```sh
# build machine (kernel-build-deb / cb-root, needs dpkg-dev + debhelper):
./scripts/build-kernel-deb.sh            # runs build-kernel.sh, then `make bindeb-pkg`
# produces linux-image-<kver>_<kver>-1_arm64.deb (+ headers, libc-dev)

# device:
dpkg -i linux-image-<kver>_<kver>-1_arm64.deb
```

The `.deb` installs the kernel to `/boot/vmlinuz-<kver>`, dtbs to
`/usr/lib/linux-image-<kver>/mediatek/`, modules to `/lib/modules/<kver>/`, and
its postinst runs `update-initramfs` (re-bundling the ciri-support touchscreen
firmware). Because the device boots via **u-root**, not GRUB, a standard install
won't refresh the boot config — so install the hook first:

```sh
install -m755 files/u-root-kernel-hook /etc/kernel/postinst.d/zz-u-root-grub
ln -s /etc/kernel/postinst.d/zz-u-root-grub /etc/kernel/postrm.d/zz-u-root-grub
```

The hook regenerates `/boot/grub/grub.cfg` (u-root format) for the new version,
reading the dtb from the Debian layout (with the old `/boot/dtb-*` layout as a
fallback). Rollback is just `apt install linux-image-<oldkver>` (or dpkg).

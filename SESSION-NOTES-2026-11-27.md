# Session notes — 2026-11-27

Backup, coreboot (non-ChromeOS) firmware prep, and the system-kernel (ciri-full)
display bring-up. This records what was done, what was learned, and what's left.

---

## 1. Backup — the unbrick path (done, verified)

| File | What |
|---|---|
| `backups/stock.rom` | Full 8 MB stock AP firmware, sha256 `695f4b54e63f0dbc80e02eba606063b05748df61897f6a33579dc42607ad5071` |

- Verified reproducible: a fresh read differs only in `RW_MISC` (0x577000–0x580000,
  the runtime NVRAM the EC rewrites). Bootblock, COREBOOT, GBB, `RO_VPD`, both
  FW_MAIN slots, RW_LEGACY are byte-identical across reads.
- `RO_VPD` (factory speaker-amp + accelerometer/gyro calibration) sha256
  `e76f89cb9ab3974ed8e8c5b74b4c4b9e98eb68c7f6748a3945c538890c844ba5` — this is
  the region that matters for calibration.
- Restore (universal unbrick):
  `./bin/flashrom -p raiden_debug_spi:target=AP -w backups/stock.rom`

## 2. Tooling (vendored, no reboot)

`bin/` + `tools/` hold host-runnable builds of: `flashrom`, `cbfstool`,
`gsctool`, `futility`, `minicom`, `cgpt`, `vbutil_kernel`. The SuzyQable
(`18d1:504a` Ti50) is driven over **USB HID** by flashrom/gsctool, so those run
from the host directly (not a container — containers couldn't see the HID path).

## 3. Coreboot firmware — non-ChromeOS, READY to flash

`coreboot/build/coreboot.rom`, sha256
`98f5e1688706b22a5e4990e5db4f92a4730d4c149e81665dc0bbc662c388865d`.

Changes vs. the original staging:
- **`CONFIG_VPD=y`, `VBOOT`/`CHROMEOS` off** — VPD works standalone; no verified
  boot, no RW_A/RW_B slots, no GBB.
- **`src/mainboard/google/geralt/linuxboot.fmd`** (new) — minimal flash map:
  `BOOTBLOCK 128K · FMAP 4K · RO_VPD(PRESERVE) 32K · RW_VPD(PRESERVE) 16K ·
  RW_MRC_CACHE(PRESERVE) 64K · COREBOOT(CBFS)`. `RO_VPD` lands at 0x21000.
- **Payload kernel PMIC fix** — `payloads/external/LinuxBoot/arm64/defconfig`
  gained `MTK_PMIC_WRAP`/`MFD_MT6397`/`REGULATOR_MT6359`/`I2C_MT65XX`/`MTK_SCPSYS`
  (the eMMC's `vmmc-supply = <&mt6359_vemc_1_ldo_reg>` needs MT6359).
- **`RO_VPD` injected** via `cbfstool … write -r RO_VPD -f` — byte-identical to
  stock (`e76f89cb…`), so speaker/accel calibration survives the flash.

Note: the toolchain (`crossgcc-aarch64`) had to be rebuilt because an earlier
bulk `sed` over the tree corrupted the binaries (a `mae`→`june` path-length
change). Rebuilt in a path-matched container (`cb-build`).

## 4. System kernel (ciri-full) — display bring-up

The hard part. The device boots Debian from USB via depthcharge (`Ctrl+U`)
fine — systemd comes up, root on `sda3` — but the **panel was black**.

### 4a. The config was sourced from Kopeć's `defconfig-google-ciri`

Coreboot gerrit **95860** (`payloads/external/LinuxBoot/arm64/defconfig-google-ciri`)
is the canonical display config for Ciri. Key display lines it has that our
`make defconfig` (generic arm64 defconfig) does **not** build-in:

```
CONFIG_DRM=y
CONFIG_DRM_MEDIATEK=y
CONFIG_DRM_MEDIATEK_DP=y
CONFIG_DRM_PANEL_HIMAX_HX83102=y      # BOE NV110WUM-L60 / IVO T109NW41 panel
CONFIG_FB=y
CONFIG_LCD_CLASS_DEVICE=y
CONFIG_BACKLIGHT_CLASS_DEVICE=y
CONFIG_BACKLIGHT_PWM=y                # panel backlight is PWM
CONFIG_PWM=y
CONFIG_PWM_MTK_DISP=y
CONFIG_PHY_MTK_MIPI_DSI=y
CONFIG_PHY_MTK_DP=y
```

### 4b. Why `=m` (modules) breaks the display

`make defconfig` sets the MT8188 board drivers `=m`. At boot the clock-controller
DT nodes have compatible `"mediatek,mt8188-vppsys0", "syscon"`; since `mtk-mmsys`
is a module it isn't present, so the **built-in `syscon`** driver binds via the
second compatible and claims the node. `mtk-mmsys` can never bind later, so the
`vppsys0` clock provider never registers → the power controller defers with
`failed to get clk at index 9` → display + 34 devices stuck. **Fix: build the
board drivers `=y`.**

Sequence of `=m`→`=y` fixes (all now in `build-kernel.sh`):
- `MTK_MMSYS`, `MTK_CMDQ`, `MTK_CMDQ_MBOX` — fixed the power-controller deferral
  (deferred count 35 → 0).
- `DRM`, `DRM_MEDIATEK`, `DRM_MEDIATEK_DP`, `DRM_PANEL_HIMAX_HX83102`,
  `PHY_MTK_MIPI_DSI`, `PHY_MTK_DP`, `BACKLIGHT_CLASS_DEVICE`, `LCD_CLASS_DEVICE`,
  `BACKLIGHT_PWM`, `PWM_MTK_DISP`.

### 4c. GCC version

The original working build recorded `aarch64-linux-gnu-gcc (Debian 14.2.0-19)`.
A Fedora-container rebuild with GCC 16.2.1 produced a kernel that behaved
differently. MediaTek + GCC 15/16 is independently known-broken (OpenWrt issue
#19469). **Use GCC 14.2.x** (Debian's cross toolchain); `build-kernel.sh` now
warns if the compiler is ≥15. (GCC turned out *not* to be the display blocker —
`MTK_MMSYS=m` was — but it's still the right pin.)

### 4d. Git / kernel-version suffix gotcha

`kernelrelease` appends `-gb8f841230b16` via `git describe`. If the build
container lacks `git` (or hits "dubious ownership" as root), the suffix is
silently dropped → kernel becomes `7.3.0-rc4`, modules install to
`7.3.0-rc4`, and it no longer matches the `7.3.0-rc4-gb8f841230b16` dirs.
Fix: `git config --global --add safe.directory '*'` (and install `git`) in the
build container.

### 4e. Remaining display issue (NOT yet fixed)

After the `=y` fixes, the log shows `mediatek-drm` probing and the MDP3
(`mediatek-disp-ovl-adaptor`) binding its rdma/merge/ethdr/padding components —
but the **DSI + panel don't bind**. Two concrete observations:
1. `mtk_disp_ovl` has **no `mt8188` entry**, only `mt8195` (the DT uses
   `"mediatek,mt8188-disp-ovl", "mediatek,mt8195-disp-ovl"`, so it falls back
   to the mt8195 driver data).
2. `POSTMASK0`/`DITHER0` (which are in `mt8188_mtk_ddp_main[]`) appear absent
   from the "Adding component match" list (only ovl/rdma/color/ccorr/aal/gamma
   + dsi showed up).

This is a driver/DT-level component-binding problem, separate from config.

## 5. Build environment

- `cb-build` (Fedora 45): coreboot + `crossgcc-aarch64` build. Mounted at the
  host path so the toolchain `--prefix` matches.
- `kernel-build` (Fedora 45): `mkimage`/`dtc`/`vbutil_kernel`/`cgpt`/`lzma` for
  `package-kpart.sh`.
- `kernel-build-deb` (Debian trixie): GCC 14.2.0 cross toolchain + `qemu-user`
  for the kernel build + `update-initramfs` chroot. **This is the one to use for
  the kernel.**
- `package-kpart.sh` needs `KVER=7.3.0-rc4-gb8f841230b16` passed explicitly when
  run in a container (the container's `make kernelrelease` drops the git suffix).
- `update-initramfs` lives at `/usr/sbin/`, not `/usr/bin/`; the chroot step
  needs `qemu-aarch64-static` copied into `rootfs/usr/bin/`.

## 6. Ti50 / CCD — reset procedure (the "TPM communication error")

After many flash reads, the Ti50 (which is the TPM + EC) got stuck busy —
depthcharge showed `TPM State: communication error`, and the GSC console spammed
`Console Busy!` / `DEBUG BUFFER FULL`. It dropped off USB entirely.

Recovery:
1. Unplug SuzyQable + charger.
2. Hold Power ~30 s (drains the always-on GSC rail; the Ti50 does **not** reset
   on AP reboot).
3. Wait ~30 s, replug charger, power on.
4. `gsctool -d 18d1:504a -f` to confirm it's back (RW 0.23.322, RO 0.0.62).
5. A clean `flashrom -p raiden_debug_spi:target=AP --flash-name` also helped
   close a stuck SPI bridge.

CCD state survives this (`State: Opened`, capabilities `Always`) — that's why a
previous session's `ccd testlab enable`/capability changes are persistent.

Also: the "firmware update" seen during an earlier CCD unlock was the dev-mode /
CCD-open transition (GSC "forgets" dev mode), **not** a change to the AP firmware
or the Ti50 that would affect the kernel's clock/display. AP firmware is
`Google_Ciri.15842.45.0` (RO) / `15842.175.0` (RW_A) / `15842.109.0` (RW_B).

## 7. Remaining work

1. **Fix the DSI/panel binding** (4e) so the USB kernel shows the panel. Likely
   a missing/incorrect `mt8188` entry in the display component drivers, or the
   missing `POSTMASK0`/`DITHER0` in the component match — check against Kopeć's
   `ciri-full` branch and the mainline `mt8188` display DT.
2. **Rebuild cleanly** via `scripts/assemble-image.sh` in a Debian distrobox
   (GCC 14 + `git config --global --add safe.directory '*'`), so modules +
   initramfs + kpart are all consistent.
3. **Flash coreboot** (once the USB kernel is proven): the image is ready
   (`coreboot/build/coreboot.rom`). Recall `first-flash.md` order — install
   Debian to eMMC *before* flashing coreboot, since coreboot replaces depthcharge
   and there's no more `Ctrl+U` afterward.
4. Verify `uname -r` = `7.3.0-rc4-gb8f841230b16` and
   `ls /sys/firmware/vpd/ro/` (the VPD calibration) once booted.

## 8. Key gotchas (quick reference)

- **`=m` board drivers + built-in `syscon`** → the module never binds → deferred
  probe. Build MT8188 board/display drivers `=y`.
- **GCC 14.2.x**, not 15/16.
- **`git` + `safe.directory '*'`** in any build container, or the kernel version
  loses its `-g<hash>` suffix and modules land in the wrong dir.
- **`update-initramfs` is `/usr/sbin/`**; the chroot needs `qemu-aarch64-static`
  in the rootfs.
- **`package-kpart.sh`** needs an explicit `KVER` when run in a container.
- **SuzyQable flash/gsctool must run on the host** (USB HID isn't visible in
  containers); `bin/flashrom` etc. are vendored for that.

# coreboot for the Duet 11 (ciri / MT8188, board "geralt")

Replacing the stock ChromeOS boot firmware with coreboot + a LinuxBoot payload,
so the device boots like a normal Linux laptop (no dev-mode warning, GRUB, etc.).
**Requires a SuzyQable** to disable write-protect and flash — do not attempt this
part without it.

## Current state (Nov 2026)

- `mb/google/geralt` **is merged** in coreboot main (gerrit 95861, merged
  2026-10-08) — the MT8188 Geralt mainboard is supported.
- The **LinuxBoot payload** work (u-root + a Linux kernel as the payload, gerrit
  95853–95860) is still in progress by Michał Kopeć (`michal@nozomi.space`).
- Boot firmware is a low-level flash: **get it wrong and the device can be
  bricked** (recoverable only via a SuzyQable + external programmer). Treat
  everything here as experimental.

## Build

```sh
./scripts/build-coreboot.sh    # clone + aarch64 cross toolchain + status
cd coreboot
make menuconfig
```

In menuconfig:

- **Mainboard → Mainboard vendor → Google**
- **Mainboard → Mainboard model → Geralt reference board**
- **Payload → Add a payload → LinuxBoot** (Kopeć's payload; if not present, fetch
  his under-review changes from gerrit first)

Then:

```sh
make -j"$(nproc)"
# output: build/coreboot.rom
```

The LinuxBoot payload itself is built from a Linux kernel + a u-root initramfs
(u-root is a Go userspace). Kopeć's `payloads/external/LinuxBoot` changes wire
this into coreboot's build; until those are merged, you may need to build u-root
separately and point coreboot at the resulting image.

## Boot splash

The cirideck logo (`files/logo/`, rendered by `scripts/make-logo.py`) is shown
from power-on to the kiosk, the same box centred on black at every stage:

| stage | what draws it |
|---|---|
| coreboot | `CONFIG_BMP_LOGO` → `files/logo/boot-logo.bmp`, rotated for the panel (`LEFT_UP`) |
| LinuxBoot payload | nothing: the payload kernel has **no display driver** (stripped from `defconfig-mediatek`), so coreboot's splash simply stays up. `clk_ignore_unused pd_ignore_unused regulator_ignore_unused` in `CONFIG_LINUX_COMMAND_LINE` stop it switching off the display clocks, power domains and panel rails it doesn't know about, and `patches/0002-…-panel-rails-boot-on.patch` keeps the panel's AVDD/AVEE rails up when the fixed regulators probe (their pinctrl states carried `output-low`, and the rails weren't `regulator-boot-on`); a blip on those rails resets the panel, which then stays black with the backlight lit |
| system kernel | `CONFIG_LOGO_LINUX_CLUT224_FILE` → `boot-logo.ppm`, with `fbcon=logo-pos:center fbcon=logo-count:1` (no penguins) |
| initramfs → tty1 | Plymouth theme `cirideck` (writerdeck package): same logo, blinking cursor |

coreboot never wired the firmware splash up on MT8188, so this needs three
local changes (in `patches/coreboot-local-changes.patch`):

- `soc/mediatek/mt8188/include/soc/memlayout.ld`: a `FRAMEBUFFER(0x62000000, 16M)`
  region (free in both coreboot's and the kernel's memory maps).
- `soc/mediatek/mt8188/ddp.c`: `mtk_ddp_ovlsys_start()`, which points OVL0
  layer 0 at that framebuffer (only MT8196 had one).
- `soc/mediatek/mt8188/soc.c`: reserve the framebuffer in bootmem, so the FIT
  loader puts it in the payload's FDT reserve map.

The FIT loader puts that reservation in the payload's FDT reserve map, and
`kexec_file_load` hands the system kernel the payload's FDT (see "The device
tree the system kernel gets" below), so the system kernel inherits it and
leaves the splash alone until its display driver takes over the panel (one
brief blink there is unavoidable).

The payload kernel must not touch the display hardware at all: besides the
DRM/panel/backlight drivers, `defconfig-mediatek` drops the IOMMU (its SMI
larb driver runtime-suspends and powers off VDOSYS0), mmsys and the
vdosys/vppsys clock drivers.

The coreboot config lives in `patches/coreboot.defconfig` (`make savedefconfig`
output; copy to `configs/` and `make defconfig KBUILD_DEFCONFIG=...`, or diff it
against `.config`), and the payload kernel config in `patches/defconfig-mediatek`
(copy to `payloads/external/LinuxBoot/arm64/`). After changing the payload config
clear the cached kernel build: `rm -rf payloads/external/LinuxBoot/build/kernel-*`.
That tree also carries the WiFi/BT dtb patch; `targets/linux.mk` (in the local
changes) re-applies `patches/0*-*.patch` whenever it re-extracts the kernel.

## The device tree the system kernel gets

On arm64, u-root's `kexec_file_load` **reuses the running payload kernel's FDT**
(`/sys/firmware/fdt`) and ignores the dtb named in `/boot/grub/grub.cfg`. So the
Debian kernel boots with the payload's dtb, built from mainline 7.3.6 plus
`patches/0001-mt8188-geralt-wifi-bt-m2-e-key.patch` (the `ciri-full` WiFi/BT
M.2 E-key nodes: `wlan_pmu`, `wifi-bt-connector`, …). Without that patch the
MT7921 is never powered (`PCIe link down, detect.quiet`) and there's no `wlan0`.

`patches/0003-mt8188-geralt-ciri-touchscreen.patch` (`ciri-full`
`e92175322e0c`) likewise adds the Himax HX83102J touchscreen on SPI1 (`hid-himax`,
firmware `himax_i2chid_100x.bin`). The touchscreen shares GPIO 25 (panel enable /
display reset) with the panel, which this kernel routes through the shared-GPIO
proxy. `build-kernel.sh` builds `CONFIG_GPIO_SHARED_PROXY` in: as a module it
only loads from the rootfs, the panel probe defers, the display binds after
the clk/genpd "unused" cleanup has switched off the display coreboot left on,
and the system hangs. Anything else `ciri-full` adds to the ciri dts needs a
payload patch the same way.
Loading the `/boot` dtb with `kexec_load` instead doesn't work: it lacks the
`/firmware/coreboot` node and the memory map coreboot fills in, so the system
kernel comes up with no RAM.

## Rebuilding

The payload kernel source, the WiFi dtb patch applied to it and the vendored
u-root live under `payloads/external/LinuxBoot/build/` (git-ignored).
`targets/linux.mk` re-applies `patches/0*-*.patch` whenever it re-extracts the
kernel, so `make clean` is safe. Likewise `targets/u-root.mk` applies
`patches/u-root-*.patch` to a fresh u-root clone; the one there gives u-root's
`boot` a `-timeout` flag (default 2 s instead of a fixed 10 s menu wait) and a
`-wait` flag (rescan block devices for up to 10 s: with the fast zstd initramfs,
init otherwise gets there before the eMMC has probed and drops to the shell). After
changing a u-root patch, `rm payloads/external/LinuxBoot/build/initramfs_u-root.cpio`
so the initramfs is rebuilt. After changing the payload's dtb source, force
the dtb and the FIT image to rebuild with `rm payloads/external/LinuxBoot/build/dtbs/stamp
payloads/external/LinuxBoot/build/Image`: coreboot's top-level make doesn't
rebuild the payload while `build/Image` exists. If the
tree has moved since the last build, `rm build/xcompile` (it caches the old
toolchain path).

The payload is kept lean for boot time: `defconfig-mediatek` builds only the
MT8188 clock/pinctrl drivers and what the payload needs (eMMC, USB storage,
ext4/vfat, the EC, kexec), and the u-root initramfs is zstd-compressed (a local
`LINUXBOOT_INITRAMFS_COMPRESSION_ZSTD` option; needs `zstd` in the build
container): unpacking the xz one took ~0.9 s of the payload kernel's 1.7 s.

The serial console runs at log level 4 (warnings) to keep it from slowing the
boot: at 115200 baud, level 7 output alone added over a second. The full debug
log is still kept in CBMEM: `cbmem -c` (and `cbmem -t` for stage timestamps)
from Debian's `coreboot-utils`, or u-root's `cbmem`.

Then write this device's RO_VPD into the ROM before flashing (see below):

```sh
cbfstool backups/stock.rom read -r RO_VPD -f ro-vpd.bin
cbfstool coreboot/build/coreboot.rom write -r RO_VPD -f ro-vpd.bin
```

## Flashing (when the SuzyQable arrives)

1. **Open CCD + disable write-protect** (via the SuzyQable):
   ```sh
   gsctool -a -o          # open CCD
   # at the CCD prompt:
   #   wp false
   #   wp false atboot
   #   ccd reset factory
   #   ccd testlab enable   # (press power button when prompted)
   ```
2. **Back up the stock firmware** — do not skip this:
   ```sh
   flashrom -p raiden_debug_spi:target=AP -r stock.rom
   ```
3. **Preserve the VPD** (speaker-amp calibration + accelerometer/gyro cal live in
   `RO_VPD`, unique per device):
   ```sh
   cbfstool stock.rom read -r RO_VPD -f ro-vpd.bin
   # linuxboot.fmd keeps RO_VPD at the stock 32 KiB; with a 16 KiB layout,
   # `truncate -s 16K ro-vpd.bin` first
   cbfstool coreboot.rom write -r RO_VPD -f ro-vpd.bin
   ```
   Without this, the speakers run ~11 dB low and the accelerometer is miscalibrated.
4. **Flash**:
   ```sh
   flashrom -p raiden_debug_spi:target=AP -w coreboot.rom
   ```
5. Reboot. It should now boot via coreboot → LinuxBoot → GRUB → your Debian.

## References

- Kopeć's firmware notes: `https://github.com/mkopec/ciri-mainline/blob/main/firmware.md`
- coreboot gerrit (Kopeć's changes): `https://review.coreboot.org/q/owner:michal%40nozomi.space`
- SuzyQable / CCD / WP (MrChromebox): `https://docs.mrchromebox.tech/docs/firmware/wp/`
- hexdump's Chromebook firmware notes (SuzyQable + GBB flags):
  `https://github.com/hexdump0815/linux-mainline-on-arm-chromebooks`

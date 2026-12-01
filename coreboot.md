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
   truncate -s 16K ro-vpd.bin            # stock region is 32 KiB, ours 16 KiB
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

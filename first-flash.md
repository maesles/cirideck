# First flash — the runbook for when the SuzyQable arrives

Everything is staged; this is the ordered, do-not-skip procedure for the day the
cable shows up. Read it once now, then follow it in order.

## Staged already

- `ciri-debian.img` — bootable Debian (USB, depthcharge). Verified.
- `coreboot/build/coreboot.rom` — coreboot + LinuxBoot payload. Built.
- `writerdeck-install-emmc` (in the `writerdeck` package) — installs Debian + grub.cfg onto the eMMC (runs on device).
- `coreboot.md`, `boot-chain.md` — reference docs.

## What you need on the day

- The SuzyQable cable.
- A **host machine** with the toolchain and USB access to the SuzyQable
  (note: a podman container may need `--device`/USB passthrough — easiest is to
  run these on the host):
  ```sh
  sudo apt install -y flashrom minicom     # flashrom >= 1.3 has raiden_debug_spi
  # cbfstool + gsctool come from coreboot/util (already in your coreboot tree)
  ```
- The USB stick with `ciri-debian.img` (or `flash.sh`).

---

## 1. Connect + open the SuzyQable

1. Plug the SuzyQable into one of the Duet's USB-C ports and the other end into
   the host. It provides both **CCD** (flash access) and a **UART serial console**.
2. Verify the serial console appears on the host:
   ```sh
   ls /dev/ttyUSB* /dev/ttyACM*
   minicom -D /dev/ttyUSB0 -b 115200    # or: screen /dev/ttyUSB0 115200
   ```
3. Open CCD and disable write-protect:
   ```sh
   gsctool -a -o
   # at the CCD console prompt:
   #   wp false
   #   wp false atboot
   #   ccd reset factory
   #   ccd testlab enable       # (press the power button when prompted)
   ```

## 2. Back up the stock firmware — DO NOT SKIP

```sh
flashrom -p raiden_debug_spi:target=AP -r stock.rom
```

Copy `stock.rom` off the device to safe storage (a different machine, cloud,
anything). This is your unbrick path and the source of the VPD calibration.
Verify it's non-trivial (`ls -la stock.rom` — should be 8 MB).

## 3. Install Debian onto the eMMC (while depthcharge still works)

1. Boot the Duet from USB: at the "OS verification is OFF" screen, **Ctrl+U**.
2. The installer is already baked into the image. Log in as `root` (password
   `root`), then:
   ```sh
   writerdeck-install-emmc        # or --yes to skip the prompt
   ```
   Confirm with `emmc` when prompted. This wipes ChromeOS from the eMMC and
   copies the running Debian + `grub.cfg`.
3. Note the output — it prints the detected **kernel version** and **SKU**.

> At this point the device can still only boot via USB (depthcharge). That's
> expected — coreboot isn't flashed yet.

## 4. Preserve the VPD (speaker + accelerometer calibration)

The per-device calibration lives in `RO_VPD` of the stock flash. Without it the
speakers run ~11 dB low and the accelerometer is wrong:

```sh
cbfstool stock.rom read -r RO_VPD -f ro-vpd.bin
truncate -s 16K ro-vpd.bin           # stock region is 32K, ours 16K
cbfstool coreboot.rom write -r RO_VPD -f ro-vpd.bin
```

(`cbfstool` is at `coreboot/util/cbfstool/cbfstool` if not on your PATH.)

## 5. Flash coreboot

```sh
flashrom -p raiden_debug_spi:target=AP -w coreboot.rom
```

## 6. First boot

Power-cycle the Duet and watch the serial console. The expected chain:

```
coreboot (DRAM/CPU init)  →  LinuxBoot (minimal kernel + u-root)  →  u-root
kexecs /boot/Image-…  →  Debian login prompt on the panel
```

Then confirm (from the serial console or once you have a shell):

```sh
mount | grep ' / '              # LABEL=rootpart ext4
uname -r                        # 7.3.0-rc4-…
dmesg | grep -i himax           # HX83102J probes + loads firmware
ls /sys/class/input/            # touch device present
```

## 7. Rollback (if it doesn't boot)

If the device is bricked or you want ChromeOS back:

```sh
flashrom -p raiden_debug_spi:target=AP -w stock.rom
```

This is why step 2 is non-negotiable.

---

## Verify-on-device items (the two unknowns)

These are the things I couldn't confirm from source alone — check them on the
first boot and adjust if needed:

1. **`grub.cfg` location/format.** `writerdeck-install-emmc` (via the zz-u-root-grub kernel hook) writes `/boot/grub/grub.cfg`
   with standard `linux`/`initrd`/`devicetree` directives (per firmware.md's
   "kexecs into the GRUB configuration"). If u-root's `boot` command can't find
   or parse it, the fix is either a different path or a u-root-native config —
   confirm by watching what u-root prints on the serial console.
2. **SKU detection.** If the auto-detected SKU is wrong (wrong dtb → no
   touchscreen/audio), edit the `devicetree` line in `/boot/grub/grub.cfg` to the
   correct `mt8188-geralt-ciri-skuN.dtb` and reboot.

## If the payload can't reach the eMMC

If LinuxBoot boots but can't find/read the eMMC (no kexec), the likely cause is a
missing MTK PMIC/regulator in the minimal payload kernel. Fix: add to
`payloads/external/LinuxBoot/arm64/defconfig` and rebuild coreboot:

```
CONFIG_MTK_PMIC_WRAP=y
CONFIG_MFD_MT6359=y   # (or MT6397 — whichever the MT8188 uses)
```

---

## Recovery — if anything goes wrong

### The golden rule

`stock.rom` + the SuzyQable = you are never hard-bricked. Every firmware-level
failure below is reversible **as long as you kept the step-2 backup**. If you do
nothing else, protect that file.

### Recovery by state

| State | Symptom | Recovery |
|---|---|---|
| Stock firmware + dev mode | Won't boot USB (Ctrl+U) | Battery drained the flags → re-set GBB flags via SuzyQable, or ChromeOS recovery |
| Stock firmware + dev mode | Want ChromeOS back | ChromeOS recovery USB |
| Coreboot flashed | **No boot at all** (brick) | `flashrom … -w stock.rom` |
| Coreboot flashed | Boots coreboot, no Debian | Serial-console debug (fix grub.cfg/PMIC), or `flashrom … -w stock.rom` |
| Coreboot flashed | Want to re-install Debian | `flashrom … -w stock.rom` → redo, or fix the boot config from USB |

### Detailed steps

**Restore stock firmware — the universal unbrick:**
```sh
flashrom -p raiden_debug_spi:target=AP -w stock.rom
```
The device is back on ChromeOS's boot firmware (depthcharge). From there you can
boot USB (dev mode) or run a ChromeOS recovery.

**Re-flash a good coreboot (if the first flash was bad):**
```sh
flashrom -p raiden_debug_spi:target=AP -w coreboot.rom
```

**ChromeOS recovery (full factory restore):**
1. On another machine: Chrome → "Chromebook Recovery Utility" extension →
   select "Lenovo Chromebook Duet 11" → write a recovery USB.
2. On the Duet: hold **Esc + Refresh (↻) + Power** → "ChromeOS is missing" screen
   → insert the recovery USB → follow prompts.
> Only works while the **stock firmware (depthcharge) is intact** — i.e. before
> flashing coreboot, or after restoring `stock.rom`.

**Battery drain reset the dev-mode/USB flags (stock firmware):**
If the device sat uncharged and now won't Ctrl+U, the crossystem flags reset. Set
persistent GBB flags via the SuzyQable (CCD open + write-protect off first):
```sh
futility gbb --set --flash --flags=0x19   # FORCE_DEV_SWITCH_ON + FORCE_DEV_BOOT_USB + short delay
```
See hexdump's README ("setting gbb flags") for the full write-protect sequence.

**Lost `stock.rom` (fallback, more work):**
The ChromeOS recovery image contains the full AP firmware. You can extract the
RO+RW regions from the recovery `.bin` and flash them with `flashrom`. This is
why step 2 is non-negotiable — a backup is far easier than reconstructing.

### Not recoverable

- **Speaker damage** from audio bring-up (wrong mixer/amp config) is hardware
  damage, not a firmware state — that's why `firmware.md` warns to leave sound
  alone until the maintainers bless it.

# Debian on the Lenovo Duet 11 (ciri / MT8188)

Goal: run a normal Debian on the Duet 11, booting from USB/SD via the stock
bootloader (depthcharge + "kpart"), **without flashing firmware**. A SuzyQable is
only needed later, for the coreboot+LinuxBoot path.

## The situation in one paragraph

Two projects exist and we're gluing them together:

- **velvet-os `imagebuilder`** already assembles a bootable SD/USB image for
  `chromebook_geralt` (board `ciri`) that boots through depthcharge using a
  ChromeOS-format "kpart" kernel partition. But it ships an old ChromeOS 6.1
  kernel: **no GPU, no sound**, and it's marked experimental.
- **Michał Kopeć's `ciri-full` kernel** (branch `ciri-full` of `mkopec/linux`)
  has essentially full mainline support — display, keyboard, touchpad,
  touchscreen, stylus, audio, Wi-Fi/BT, GPU (Panfrost + panvk), video decode,
  suspend, thermal, rotation. Only the camera is partial. Its "supported" boot
  path is coreboot+LinuxBoot (firmware flash, still under review).

The bridge: **build `ciri-full`, package it as a kpart, and boot it via
depthcharge.** That gives full hardware support with no firmware flash.

---

## Prerequisites

- A **Linux build machine** (any x86 box). Toolchain + tools:
  ```sh
  sudo apt install -y \
    gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
    flex bison bc libssl-dev \
    u-boot-tools vboot-utils xz-utils \
    gdisk e2fsprogs kmod \
    debootstrap qemu-user-static \
    curl jq git
  ```

  (`vboot-utils` provides `cgpt` + `vbutil_kernel` on Debian; on Ubuntu install
  `cgpt` and `vboot-kernel-utils` instead. `e2fsprogs` provides `mke2fs`.)
- A **USB stick or microSD (8 GB+)**, and (for safety) a ChromeOS recovery USB.
- The Duet 11 in **Developer Mode** with **USB boot enabled** (see below).

---

## Step 0 — Developer Mode + allow USB boot (on the Duet)

1. Power off. For this detachable (no fixed keyboard): hold **Vol− + Vol+**, then
   press **Power**. At the recovery prompt, press **Vol+**, navigate to
   "confirm disabling OS verification" with the volume keys, confirm with Power.
   First transition takes ~10 min and **wipes the device**.
2. Let it boot to the login screen. Press **Ctrl+Alt+F2** (`→` key), log in as
   **`chronos`** (no password in dev mode), then:
   ```sh
   sudo crossystem dev_boot_usb=1 dev_boot_signed_only=0
   ```
3. Reboot. At the "OS verification is OFF" screen, **Ctrl+U** boots from USB/SD.

> For console output while bring-up debugging, hexdump's `cmdline.usb` variant
> routes console to a USB serial adapter; the default cmdline uses the
> SuzyQable's UART (`console=ttyS0,115200`). You'll want the SuzyQable for that.

---

## Step 1 — build the kernel

```sh
./scripts/build-kernel.sh
```

Produces `linux/arch/arm64/boot/Image` and
`linux/arch/arm64/boot/dts/mediatek/mt8188-geralt-ciri-sku*.dtb`.

## Step 2 — package it as a kpart

```sh
./scripts/package-kpart.sh
```

Produces `vmlinux.kpart` (a ChromeOS kernel partition containing the lzma kernel +
the initramfs + all 8 ciri device trees + the command line). The initramfs is what
carries the touchscreen firmware.

## Step 3 — build a Debian rootfs

```sh
sudo ./scripts/make-rootfs.sh
```

Produces `rootfs/` (Debian **trixie** — current stable, arm64, minimal). Trixie is
needed because `firmware-mediatek` (the MT7921 WiFi/BT firmware) only exists in
trixie+, not bookworm.

## Step 4 — ciri-support package + firmware

`ciri-support` is now built by `scripts/build-packages.sh` (from
`ciri-mainline/package/build.sh`) and published to the writerdeck apt repo; the
rootfs gets it as a dependency of the `writerdeck` package. Its postinst runs
`ciri-firmware-update`, which downloads the ChromeOS recovery image (~1.8 GB) to
extract the touchscreen + camera SCP firmware — unless `cache/firmware/` already
has them (make-rootfs.sh restores that cache first). See `README.md`.

## Step 5 — assemble the bootable image

```sh
make packages repo   # .debs -> local signed apt repo (as you)
make image           # sudo: rootfs from the repo -> kpart -> image
```

Builds the rootfs by `apt install writerdeck` from the local repo (kernel .deb,
`ciri-support`, kiosk; the kernel's postinst builds the **initramfs** with the
touchscreen firmware), packages the kpart (kernel + initrd + dtbs), and assembles the image —
**loop-free**, so it works in a container with no loop devices. The GPT layout is
`p1=KernelA` (our kpart), `p2=KernelB` (spare), `p3=root` (ext4, `LABEL=rootpart`).
There is no separate `/boot` partition — the kpart carries the kernel + initrd +
dtbs, and depthcharge boots it directly.

With the initramfs in place, the **touchscreen works** (the Himax driver loads its
firmware from the initrd at probe time), alongside display/keyboard/touchpad/GPU/
audio/suspend. The only thing still absent is the camera.

## Step 6 — write and boot

```sh
sudo ./scripts/flash.sh          # safe device selection + dd
```

Insert the USB/SD, power on to the "OS verification is OFF" screen, press
**Ctrl+U**. Expand the root partition afterward (`growpart`/`resize2fs`).

---

## First boot — what to check

Once you press **Ctrl+U** (with a SuzyQable on the UART if you have one):

1. **Boot itself:** the kernel + initramfs messages appear on the serial console
   (`console=ttyS0,115200`), then a login prompt on the panel. If nothing appears,
   the kpart/initrd wasn't accepted — look at `package-kpart.sh`.
2. **Root mounted:** `mount | grep ' / '` shows the btrfs root as `LABEL=rootpart`,
   and `uname -r` reports a `7.3-rc…`-ish ciri-full kernel.
3. **Touchscreen (the thing we just wired in):**
   ```sh
   dmesg | grep -i himax                 # HX83102J probe + firmware load
   ls /sys/class/input/                  # should list a touch device
   libinput list-devices 2>/dev/null | grep -i touch
   ```
   If the driver probes but the firmware fails, the initrd didn't carry the blob —
   check the hook ran: `lsinitramfs /boot/initrd.img-* | grep himax`.
4. **GPU / Wi-Fi / audio:**
   ```sh
   dmesg | grep -iE 'panfrost|mt7921|snd|mtk' | grep -iE 'probe|firmware|error'
   ```
5. **Suspend:** `systemctl suspend`, then wake — the display should come back
   (Kopeć reports this works on `ciri-full`).

---

## The command line (baked into the kpart)

`package-kpart.sh` bakes in:

```
console=tty1 console=ttyS0,115200 earlycon root=LABEL=rootpart rootwait ro fsck.fix=yes fsck.repair=yes net.ifnames=0 ipv6.disable=1 noresume
```

Root is mounted by filesystem label (`LABEL=rootpart`, set on p4 at assembly), so
the initramfs resolves it — no hard-coded partition number. `console=ttyS0,115200`
puts a console on the SuzyQable's UART for debugging.

---

## Future: coreboot + LinuxBoot (SuzyQable)

Once you have a SuzyQable and want the "proper" boot (no dev-mode warning, boots
like a normal laptop via GRUB, survives battery drain):

1. Disable write-protect and open CCD via the SuzyQable (`gsctool`), then
   `flashrom` the coreboot + LinuxBoot image.
2. Kopeć's coreboot changes are under review on `review.coreboot.org` (search
   `owner:michal@nozomi.space`). Until merged, you'd build coreboot from those
   changes.
3. With that firmware, GRUB kexecs the installed system — at which point this is
   just "install Debian normally with the `ciri-full` kernel."

We'll tackle this separately; the USB path above works today without it.

---

## Honest caveats

- **Camera** is the only thing not working on `ciri-full` (partial, out-of-tree).
- The **kernel partition is 128 MiB** (the size `create-image.sh` gives KernelA/B);
  the lzma kernel + initrd FIT is ~30–40 MiB, so there's headroom.
- The **kernel command line is fixed** in the kpart; changing `root=` means
  repackaging.
- This is **assemble-it-yourself**, not a turnkey ISO. The pipeline is scripted
  end to end, but it has **not been test-booted** — the first `Ctrl+U` boot is
  where any assembly issue (GPT/cgpt interop, depthcharge accepting the dev-signed
  kpart) will surface.

## Sources

- Kernel: `https://github.com/mkopec/linux` (branch `ciri-full`)
- Kernel status/config: `https://github.com/mkopec/ciri-mainline`
- Bootable image tooling: `https://github.com/velvet-os/imagebuilder`
- kpart packaging reference: `https://github.com/hexdump0815/linux-chromeos-kernel/blob/master/readme.grt`
- Bring-up thread: `https://github.com/hexdump0815/linux-mainline-on-arm-chromebooks/issues/39`

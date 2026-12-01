# Boot chain: coreboot → LinuxBoot → Debian

The "proper" firmware boot for the Duet 11. This is the plan we're building toward
once the SuzyQable arrives; the flash parts are not doable until then.

## Why two kernels

Chromebook SPI flash is small (~8 MB), and our full `ciri-full` kernel + initrd is
~44 MB — it can never fit in the CBFS. So LinuxBoot splits the world in two:

| Kernel | Where it lives | Size | Job |
|---|---|---|---|
| **Payload kernel** (minimal) | SPI flash, inside the CBFS | ~2–4 MB | Initialize storage, then `kexec` the real kernel |
| **System kernel** (`ciri-full`) | eMMC, `/boot` | 42 MB (10 MB lzma) | The actual Debian kernel with full hardware support |

The payload kernel is built by coreboot's LinuxBoot "Compile kernel" option
(Kopeć's minimal MediaTek config: MT8188 eMMC/USB storage + `CONFIG_KEXEC`).
It does **not** need display/audio/touchscreen — just storage + kexec.

## Where everything lives

- **SPI flash** (flashed via SuzyQable): coreboot (DRAM/CPU/EC init + MediaTek
  blobs) + the LinuxBoot payload (minimal kernel + u-root initramfs) in the CBFS.
- **eMMC**: a simple GPT with one ext4 root partition (`LABEL=rootpart`),
  containing Debian and, under `/boot`:
  - `Image-<kver>` — the full ciri-full system kernel
  - `initrd.img-<kver>` — the Debian initrd (with touchscreen firmware)
  - `dtb-<kver>/mt8188-geralt-ciri-sku*.dtb` — the full ciri device trees
  - `grub.cfg` — the boot config u-root parses

Note: with coreboot + LinuxBoot we no longer need the ChromeOS **kpart**
(`KernelA`/`KernelB`) partitions — those were a depthcharge-ism. The eMMC is just
one ext4 partition.

## Boot sequence

1. Power on → **coreboot** initializes DRAM, CPU, EC, and display.
2. coreboot loads the **LinuxBoot FIT** (minimal kernel + u-root) from CBFS.
3. The minimal kernel boots with **u-root** (Go userspace) as its initramfs.
4. u-root initializes the **eMMC**, mounts the root, and reads the boot config.
5. u-root **kexecs** the system kernel: `Image-<kver>` + `initrd.img-<kver>` +
   the ciri device tree, with `root=LABEL=rootpart …`.
6. The full kernel boots, the Debian initrd mounts root, Debian comes up.

## The critical detail: the device tree

coreboot's `devicetree.cb` produces only a *minimal* DT (coreboot's view of the
board). The full ciri kernel needs the *full* device tree — touchscreen, audio
codec/amps, panel, etc. So **u-root must load the ciri dtb from `/boot` and hand
it to the kexec'd kernel** — it is not provided by coreboot.

This means u-root's kexec step carries four things:

```
kernel   = /boot/Image-<kver>
initrd   = /boot/initrd.img-<kver>
dtb      = /boot/dtb-<kver>/mt8188-geralt-ciri-sku<N>.dtb   # which SKU?
cmdline  = root=LABEL=rootpart rootwait ro ...
```

## Open items to nail down (before flashing)

1. **SKU selection.** There are 8 dtbs (`sku0`–`sku7`) for different panel/codec/
   amp combos. u-root must pick the right one — either coreboot reports the SKU
   (panel detection at init) or u-root probes. Needs Kopeć's actual u-root
   config/script to confirm.
2. **Config format.** firmware.md says u-root "kexecs into the GRUB
   configuration" — i.e., it parses `grub.cfg` (so the Debian install just has
   normal GRUB). Confirm whether it's grub.cfg or a u-root-specific config.
3. **Payload load address.** Our `kernel.itb` uses `-a 0`; the LinuxBoot FIT needs
   a real RAM address (verify against Kopeć's config, likely `0x40000000`).
4. **eMMC install script.** We need a small "install to eMMC" step: repartition
   the eMMC (one ext4), copy our rootfs + `/boot` (kernel/initrd/dtbs), write
   grub.cfg. This is basically our existing `assemble-image.sh` but writing to
   `/dev/mmcblk0` instead of an image file.

## How this maps to what we already built

- `ciri-full` kernel → the **system kernel** (already built).
- `initrd.img` with touchscreen firmware → the **system initrd** (already built).
- `mt8188-geralt-ciri-sku*.dtb` → the **device trees** (already built).
- The Debian rootfs → the **eMMC root** (already built, just needs installing).

So the only genuinely new pieces are the **payload kernel + u-root** (built by
coreboot's LinuxBoot) and the **eMMC install + grub.cfg** step. Everything else
we already produce today.

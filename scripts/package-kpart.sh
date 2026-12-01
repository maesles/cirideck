#!/usr/bin/env bash
set -euo pipefail

# Package the built kernel + initramfs + device trees as a ChromeOS "kpart"
# kernel partition for depthcharge. This mirrors what velvet-tools' `vtbuild`
# does at its core: an lzma kernel + initrd + dtbs packed into a FIT image,
# then wrapped with vbutil_kernel.
#
# Requires (on the host): u-boot-tools (mkimage), vboot-utils (vbutil_kernel), lzma/xz.
# Output: vmlinux.kpart

KERNEL_DIR="${KERNEL_DIR:-$PWD/linux}"
ROOTFS_DIR="${ROOTFS_DIR:-$PWD/rootfs}"
KVER="${KVER:-$(make -C "$KERNEL_DIR" -s kernelrelease)}"
OUT="${OUT:-$PWD/vmlinux.kpart}"
FIT_OUT="${FIT_OUT:-$PWD/linux.fit}"

# Root is mounted by filesystem label (matches the LABEL=rootpart we create).
CMD_LINE="console=tty1 console=ttyS0,115200 earlycon root=LABEL=rootpart rootwait ro fsck.fix=yes fsck.repair=yes net.ifnames=0 ipv6.disable=1 noresume fbcon=rotate:3"

for t in mkimage vbutil_kernel lzma; do
  command -v "$t" >/dev/null 2>&1 || { echo "error: $t not found" >&2; exit 1; }
done

INITRD="$ROOTFS_DIR/boot/initrd.img-$KVER"
[ -f "$INITRD" ] || { echo "error: $INITRD not found — run update-initramfs first" >&2; exit 1; }

cd "$KERNEL_DIR"

echo ">> compressing kernel + staging initrd ..."
cp arch/arm64/boot/Image Image
lzma -9 -z -f -k Image            # -> Image.lzma
cp "$INITRD" initrd.img.xz
printf '%s\n' "$CMD_LINE" > cmdline
dd if=/dev/zero of=bootloader.bin bs=512 count=1 status=none

echo ">> building FIT (kernel + initrd + ciri dtbs) ..."
DTS=( arch/arm64/boot/dts/mediatek/mt8188-geralt-ciri-sku*.dtb )
if [ "${#DTS[@]}" -eq 0 ]; then
  echo "error: no ciri device trees found — run build-kernel.sh first" >&2
  exit 1
fi
MKIMG_DTB=()
for d in "${DTS[@]}"; do MKIMG_DTB+=(-b "$d"); done
mkimage -D "-I dts -O dtb -p 2048" -f auto -A arm64 -O linux -T kernel \
  -C lzma -a 0 -d Image.lzma -i initrd.img.xz "${MKIMG_DTB[@]}" kernel.itb

echo ">> packaging kpart ..."
vbutil_kernel --pack "$OUT" \
  --keyblock /usr/share/vboot/devkeys/kernel.keyblock \
  --signprivate /usr/share/vboot/devkeys/kernel_data_key.vbprivk \
  --version 1 \
  --config cmdline \
  --bootloader bootloader.bin \
  --vmlinuz kernel.itb \
  --arch arm

cp -f kernel.itb "$FIT_OUT"    # keep the FIT for coreboot's "A FIT payload"

rm -f Image Image.lzma initrd.img.xz cmdline bootloader.bin kernel.itb
echo "done -> $OUT  (FIT kept at $FIT_OUT)"

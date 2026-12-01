#!/usr/bin/env bash
set -euo pipefail

# Assemble a bootable Debian image for the Lenovo Duet 11 (ciri / MT8188).
#
# Full pipeline:
#   kernel -> rootfs -> ciri-support -> initramfs (with touchscreen fw) -> kpart -> image
#
# The image assembly is LOOP-FREE (works in a container with no loop devices):
# cgpt/sgdisk operate directly on the image file, the kpart is written with dd,
# and the root filesystem is populated with `mke2fs -E offset -d` (no mount).
#
# GPT layout:
#   p1 KernelA  ChromeOS "kernel" type, 128 MiB  <- our kpart (priority 10, successful)
#   p2 KernelB  ChromeOS "kernel" type, 128 MiB  (spare)
#   p3 root     Linux filesystem (ext4), rest, LABEL=rootpart
#
# Root is found by LABEL (root=LABEL=rootpart), so there is no separate /boot
# partition — the kpart carries the kernel + initrd + dtbs, and depthcharge
# boots it directly.

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
. "$ROOT/scripts/lib.sh"

KERNEL_DIR="${KERNEL_DIR:-$ROOT/linux}"
ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
OUT="${OUT:-$ROOT/ciri-debian.img}"
IMAGESIZE="${IMAGESIZE:-3072M}"
KPART="$ROOT/vmlinux.kpart"

for t in cgpt sgdisk mke2fs dd truncate; do
  command -v "$t" >/dev/null 2>&1 || {
    echo "error: $t not found — install vboot-utils gdisk e2fsprogs coreutils" >&2
    exit 1
  }
done

echo "=== [1/6] kernel ==="
"$ROOT/scripts/build-kernel.sh"

echo "=== [2/6] rootfs ==="
"$ROOT/scripts/make-rootfs.sh"

echo "=== [3/6] ciri-support ==="
"$ROOT/scripts/install-support.sh"

echo "=== [3b] obsidian (ARM64 AppImage) ==="
"$ROOT/scripts/fetch-obsidian.sh"

echo "=== [4/6] install kernel + modules into rootfs ==="
KVER="$(make -C "$KERNEL_DIR" -s kernelrelease)"
make -C "$KERNEL_DIR" ARCH=arm64 modules_install INSTALL_MOD_PATH="$ROOTFS_DIR"
depmod -b "$ROOTFS_DIR" "$KVER" || true
install -Dm644 "$KERNEL_DIR/arch/arm64/boot/Image" "$ROOTFS_DIR/boot/Image-$KVER"
install -Dm644 "$KERNEL_DIR/.config"    "$ROOTFS_DIR/boot/config-$KVER"
install -Dm644 "$KERNEL_DIR/System.map" "$ROOTFS_DIR/boot/System.map-$KVER"
mkdir -p "$ROOTFS_DIR/boot/dtb-$KVER"
cp "$KERNEL_DIR"/arch/arm64/boot/dts/mediatek/mt8188-geralt-ciri-sku*.dtb \
   "$ROOTFS_DIR/boot/dtb-$KVER/"

echo "=== [5/6] initramfs (bundles the touchscreen firmware) ==="
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get install -y zstd || true
chroot_run "$ROOTFS_DIR" update-initramfs -c -k "$KVER"

echo "=== [6/6] kpart + image ==="
KVER="$KVER" OUT="$KPART" "$ROOT/scripts/package-kpart.sh"

# final rootfs bits (written here so mke2fs -d picks them up)
cat > "$ROOTFS_DIR/etc/fstab" <<'EOF'
LABEL=rootpart / ext4 defaults,noatime,nodiratime,errors=remount-ro 0 1
EOF
echo "nameserver 1.1.1.1" > "$ROOTFS_DIR/etc/resolv.conf"
echo "ciri" > "$ROOTFS_DIR/etc/hostname"

# ship the eMMC installer in the image so it's ready after USB boot
install -Dm755 "$ROOT/install-to-emmc.sh" "$ROOTFS_DIR/root/install-to-emmc.sh"

# drop the qemu helper before shipping the image
rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"

# ---- assemble the image (loop-free) ----
P3_BYTES=$((532480 * 512))   # 260 MiB (root)

rm -f "$OUT"
truncate -s "$IMAGESIZE" "$OUT"

# ChromeOS GPT on the file: kernel A/B with priority/successful/tries, then root
cgpt create "$OUT"
cgpt add -i 1 -t kernel -b 8192   -s 262144 -l KernelA -S 1 -T 2 -P 10 "$OUT"
cgpt add -i 2 -t kernel -b 270336 -s 262144 -l KernelB -S 0 -T 2 -P 5  "$OUT"
sgdisk -n 3:532480:0 -t 3:8300 -c 3:root "$OUT"

# kernel partition (p1)
dd if="$KPART" of="$OUT" bs=1M seek=4 conv=notrunc status=progress

# root filesystem (p3): build a standalone ext4 image of exactly p3's size, then
# write it at p3's offset. This leaves the backup GPT (last ~33 sectors) intact —
# `mke2fs -E offset` would size the fs to the whole file and overrun it.
IMG_BYTES=$(stat -c%s "$OUT")
ROOT_SIZE=$((IMG_BYTES - P3_BYTES - 1048576))   # root = image - 260 MiB - 1 MiB (backup GPT + margin)
ROOT_IMG="$ROOT/root.ext4"
rm -f "$ROOT_IMG"
truncate -s "$ROOT_SIZE" "$ROOT_IMG"
mke2fs -F -d "$ROOTFS_DIR" -L rootpart -O '^has_journal' -m 2 "$ROOT_IMG"
dd if="$ROOT_IMG" of="$OUT" bs=1M seek=260 conv=notrunc,sparse status=progress
rm -f "$ROOT_IMG"

echo
echo "image ready: $OUT"
echo "write with:  sudo dd if=$OUT of=/dev/sdX bs=4M status=progress conv=fsync"

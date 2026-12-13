#!/usr/bin/env bash
set -euo pipefail

# Assemble a bootable Debian image for the Lenovo Duet 11 (ciri / MT8188).
#
# Full pipeline:
#   packages (.debs) -> local apt repo -> rootfs (apt install writerdeck) -> kpart -> image
#
# The rootfs gets the kernel, ciri-support and the kiosk from the apt repo, so
# the image is exactly what `apt upgrade` will later maintain on the device.
# SKIP_PACKAGES=1 reuses the existing local repo (no kernel rebuild).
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

. "$(dirname "$0")/config.sh"
cd "$ROOT"

ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
IMAGE_OUT="${IMAGE_OUT:-$ROOT/ciri-debian.img}"
IMAGESIZE="${IMAGESIZE:-3072M}"
KPART="$ROOT/vmlinux.kpart"

for t in cgpt sgdisk mke2fs dd truncate; do
  command -v "$t" >/dev/null 2>&1 || {
    echo "error: $t not found — install vboot-utils gdisk e2fsprogs coreutils" >&2
    exit 1
  }
done

if [ "${SKIP_PACKAGES:-0}" != "1" ]; then
  echo "=== [1/5] packages ==="
  "$ROOT/scripts/build-packages.sh"
  echo "=== [2/5] local apt repo ==="
  "$ROOT/scripts/publish-repo.sh"
else
  echo "=== [1-2/5] SKIP_PACKAGES=1: using the existing repo at $APT_REPO_DIR ==="
fi

echo "=== [3/5] rootfs (apt install writerdeck) ==="
ROOTFS_DIR="$ROOTFS_DIR" "$ROOT/scripts/make-rootfs.sh"

if [ "${WITH_OBSIDIAN:-0}" = "1" ]; then
  echo "=== [3b] obsidian (ARM64 AppImage) ==="
  ROOTFS_DIR="$ROOTFS_DIR" "$ROOT/scripts/fetch-obsidian.sh"
fi

echo "=== [4/5] kpart ==="
ROOTFS_DIR="$ROOTFS_DIR" OUT="$KPART" "$ROOT/scripts/package-kpart.sh"

echo "=== [5/5] image ==="
# final rootfs bits (written here so mke2fs -d picks them up)
cat > "$ROOTFS_DIR/etc/fstab" <<'EOF'
LABEL=rootpart / ext4 defaults,noatime,nodiratime,errors=remount-ro 0 1
EOF
echo "nameserver 1.1.1.1" > "$ROOTFS_DIR/etc/resolv.conf"
echo "ciri" > "$ROOTFS_DIR/etc/hostname"

# drop the qemu helper before shipping the image
rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"

# ---- assemble the image (loop-free) ----
P3_BYTES=$((532480 * 512))   # 260 MiB (root)

rm -f "$IMAGE_OUT"
truncate -s "$IMAGESIZE" "$IMAGE_OUT"

# ChromeOS GPT on the file: kernel A/B with priority/successful/tries, then root
cgpt create "$IMAGE_OUT"
cgpt add -i 1 -t kernel -b 8192   -s 262144 -l KernelA -S 1 -T 2 -P 10 "$IMAGE_OUT"
cgpt add -i 2 -t kernel -b 270336 -s 262144 -l KernelB -S 0 -T 2 -P 5  "$IMAGE_OUT"
sgdisk -n 3:532480:0 -t 3:8300 -c 3:root "$IMAGE_OUT"

# kernel partition (p1)
dd if="$KPART" of="$IMAGE_OUT" bs=1M seek=4 conv=notrunc status=progress

# root filesystem (p3): build a standalone ext4 image of exactly p3's size, then
# write it at p3's offset. This leaves the backup GPT (last ~33 sectors) intact —
# `mke2fs -E offset` would size the fs to the whole file and overrun it.
IMG_BYTES=$(stat -c%s "$IMAGE_OUT")
ROOT_SIZE=$((IMG_BYTES - P3_BYTES - 1048576))   # root = image - 260 MiB - 1 MiB (backup GPT + margin)
ROOT_IMG="$ROOT/root.ext4"
rm -f "$ROOT_IMG"
truncate -s "$ROOT_SIZE" "$ROOT_IMG"
mke2fs -F -d "$ROOTFS_DIR" -L rootpart -O '^has_journal' -m 2 "$ROOT_IMG"
dd if="$ROOT_IMG" of="$IMAGE_OUT" bs=1M seek=260 conv=notrunc,sparse status=progress
rm -f "$ROOT_IMG"

echo
echo "image ready: $IMAGE_OUT"
echo "write with:  sudo dd if=$IMAGE_OUT of=/dev/sdX bs=4M status=progress conv=fsync"

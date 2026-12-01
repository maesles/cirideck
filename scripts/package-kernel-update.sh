#!/usr/bin/env bash
# Package the built kernel (as installed under rootfs/) for transfer to the device.
#
# RUN ON THE HOST. Produces a tarball that scripts/install-kernel-update.sh
# consumes on the device.
#
# By default it packages the full update (Image + dtbs + modules + initrd).
# For a same-version config-only change (like the WiFi =y fix), pass --image-only
# to ship just the kernel Image.
#
# Usage:
#   ./scripts/package-kernel-update.sh              # full package
#   ./scripts/package-kernel-update.sh --image-only
#   OUT=/path/out.tgz ./scripts/package-kernel-update.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
OUT="${OUT:-$ROOT/kernel-update.tar.gz}"

IMAGE_ONLY=0
[ "${1:-}" = "--image-only" ] && IMAGE_ONLY=1

KVER="$(ls "$ROOTFS_DIR/boot/Image-"* 2>/dev/null | sed 's/.*Image-//' | sort -u | tail -1)"
[ -n "$KVER" ] || { echo "error: no boot/Image-* in $ROOTFS_DIR — build + install into rootfs first" >&2; exit 1; }
echo ">> packaging kernel $KVER -> $OUT"

if [ "$IMAGE_ONLY" -eq 1 ]; then
  tar -C "$ROOTFS_DIR" -czf "$OUT" "boot/Image-$KVER"
else
  tar -C "$ROOTFS_DIR" -czf "$OUT" \
    "boot/Image-$KVER" \
    "boot/System.map-$KVER" \
    "boot/config-$KVER" \
    "boot/dtb-$KVER" \
    "boot/initrd.img-$KVER" \
    "lib/modules/$KVER"
fi

echo ">> wrote $OUT"
echo ">> copy it to a FAT32 USB stick, then on the device run:"
echo ">>   ./scripts/install-kernel-update.sh /mnt/usb/kernel-update.tar.gz"

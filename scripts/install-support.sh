#!/usr/bin/env bash
set -euo pipefail

# Build + install the ciri-support Debian package into the rootfs.
#
# The postinst's ciri-firmware-update downloads the ~1.8 GB ChromeOS recovery
# image to extract the touchscreen + camera firmware. We cache those extracted
# blobs (a few MB) in cache/firmware/ and restore them before the install, so the
# postinst sees them already present and skips the download on rebuilds.
#
# To force a fresh download:  rm -rf cache/firmware/
#
# Source: https://github.com/mkopec/ciri-mainline

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/lib.sh"

ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
SRC_DIR="${SRC_DIR:-$ROOT/ciri-mainline}"
FW_CACHE="$ROOT/cache/firmware"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
[ -d "$ROOTFS_DIR" ] || { echo "error: $ROOTFS_DIR not found — run make-rootfs.sh first" >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || { echo "error: dpkg-deb not found" >&2; exit 1; }

# restore cached ChromeOS-only firmware so the postinst skips the 1.8 GB download
if [ -d "$FW_CACHE" ]; then
  echo ">> restoring cached ChromeOS firmware ..."
  cp -a "$FW_CACHE"/. "$ROOTFS_DIR/lib/firmware/"
fi

# clone the repo if needed
if [ ! -d "$SRC_DIR/.git" ]; then
  echo ">> cloning ciri-mainline ..."
  git clone https://github.com/mkopec/ciri-mainline.git "$SRC_DIR"
fi

echo ">> building ciri-support .deb from source ..."
( cd "$SRC_DIR" && ./package/build.sh )
DEB="$(ls "$SRC_DIR"/dist/ciri-support_*_all.deb 2>/dev/null | head -1)"
[ -n "$DEB" ] || { echo "error: ciri-support build failed (no .deb in $SRC_DIR/dist)" >&2; exit 1; }
echo ">> built $DEB"

echo ">> installing into rootfs ..."
cp "$DEB" "$ROOTFS_DIR/tmp/ciri-support.deb"
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get update
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get install -y /tmp/ciri-support.deb
rm -f "$ROOTFS_DIR/tmp/ciri-support.deb"

# cache the extracted firmware for the next rebuild
echo ">> caching the extracted ChromeOS firmware ..."
mkdir -p "$FW_CACHE/mediatek/mt8188"
for f in himax_i2chid_1002.bin himax_i2chid_1003.bin himax_i2chid_1004.bin; do
  [ -f "$ROOTFS_DIR/lib/firmware/$f" ] && cp -a "$ROOTFS_DIR/lib/firmware/$f" "$FW_CACHE/"
done
[ -f "$ROOTFS_DIR/lib/firmware/mediatek/mt8188/scp-dual.img" ] && \
  cp -a "$ROOTFS_DIR/lib/firmware/mediatek/mt8188/scp-dual.img" "$FW_CACHE/mediatek/mt8188/"

echo "done"

#!/usr/bin/env bash
set -euo pipefail

# Download the latest Obsidian ARM64 AppImage and install it into the rootfs,
# plus the Electron deps + the libz symlink it needs on ARM64. Makes
# WRITERDECK_MODE=obsidian ready to go without manual setup.
#
# Uses --appimage-extract-and-run in the launcher, so libfuse2 is NOT needed.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/lib.sh"

ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
DEST="$ROOTFS_DIR/usr/local/bin/Obsidian.AppImage"
OBSIDIAN_DEPS="libnss3 libnspr4 libatk1.0-0 libatk-bridge2.0-0 libcups2 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxrandr2 libgbm1 libasound2 zlib1g"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
[ -d "$ROOTFS_DIR" ] || { echo "error: $ROOTFS_DIR not found — run make-rootfs.sh first" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "error: jq not found" >&2; exit 1; }

echo ">> installing Electron deps for Obsidian ..."
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get install -y $OBSIDIAN_DEPS

if [ -s "$DEST" ] && [ "${FORCE:-0}" != "1" ]; then
  echo ">> Obsidian.AppImage already present, skipping download (FORCE=1 to re-fetch) ..."
else
  echo ">> resolving latest Obsidian arm64 AppImage ..."
  API="https://api.github.com/repos/obsidianmd/obsidian-releases/releases/latest"
  URL="$(curl -fsSL "$API" | jq -r '.assets[].browser_download_url' | grep -iE 'arm64.*\.AppImage$' | head -1)"
  [ -n "$URL" ] || { echo "error: couldn't resolve the arm64 AppImage URL" >&2; exit 1; }
  echo ">> downloading $URL"
  curl -fL "$URL" -o "$DEST"
  chmod 755 "$DEST"
fi

# ARM64 quirk: Obsidian's Electron looks for libz.so, Debian ships libz.so.1
chroot_run "$ROOTFS_DIR" sh -c 'ln -sf /usr/lib/aarch64-linux-gnu/libz.so.1 /usr/lib/aarch64-linux-gnu/libz.so && ldconfig'

echo "done -> $DEST"

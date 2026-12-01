#!/usr/bin/env bash
# Install a packaged kernel update onto the running Debian (eMMC).
#
# RUN THIS ON THE DEVICE (as root). It installs a kernel Image (and, when
# present, dtbs / modules / initrd) from a directory or a tarball onto the
# eMMC's /boot and /lib/modules, backs up the current Image, and rewrites
# /boot/grub/grub.cfg only if the kernel version actually changes.
#
# Usage:
#   ./install-kernel-update.sh /mnt/usb                    # a mounted update dir
#   ./install-kernel-update.sh /mnt/usb/kernel-update.tar.gz
#
# Update source layout (all optional except boot/Image-<kver>):
#   boot/Image-<kver>
#   boot/System.map-<kver>
#   boot/config-<kver>
#   boot/initrd.img-<kver>
#   boot/dtb-<kver>/mt8188-geralt-ciri-sku*.dtb
#   lib/modules/<kver>/
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
SRC="${1:-}"
[ -n "$SRC" ] || { echo "usage: $0 <update-dir-or-tarball>" >&2; exit 1; }

for t in tar rsync depmod; do
  command -v "$t" >/dev/null 2>&1 || { echo "error: $t not found" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -f "$SRC" ]; then
  echo ">> extracting $SRC"
  tar -C "$WORK" -xzf "$SRC"
  SRCDIR="$WORK"
else
  SRCDIR="$SRC"
fi

KVER="$(ls "$SRCDIR/boot/Image-"* 2>/dev/null | sed 's/.*Image-//' | sort -u | tail -1)"
[ -n "$KVER" ] || { echo "error: no boot/Image-* found in update source" >&2; exit 1; }
echo ">> update kernel: $KVER   (currently booted: $(uname -r))"

# SKU for grub.cfg (same detection as install-to-emmc.sh)
SKU="$(tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null | grep -o 'sku[0-9]' | head -1)"
[ -n "$SKU" ] || SKU="sku0"

# Back up the current kernel Image before touching anything.
CUR="$(ls /boot/Image-* 2>/dev/null | sed 's/.*Image-//' | sort -u | tail -1)"
if [ -n "$CUR" ] && [ -f "/boot/Image-$CUR" ] && [ ! -f "/boot/Image-$CUR.bak" ]; then
  echo ">> backing up /boot/Image-$CUR -> /boot/Image-$CUR.bak"
  cp -a "/boot/Image-$CUR" "/boot/Image-$CUR.bak"
fi

echo ">> installing kernel + dtbs to /boot"
install -Dm644 "$SRCDIR/boot/Image-$KVER" "/boot/Image-$KVER"
[ -f "$SRCDIR/boot/System.map-$KVER" ] && install -Dm644 "$SRCDIR/boot/System.map-$KVER" "/boot/System.map-$KVER" || true
[ -f "$SRCDIR/boot/config-$KVER" ]   && install -Dm644 "$SRCDIR/boot/config-$KVER"   "/boot/config-$KVER"   || true
[ -f "$SRCDIR/boot/initrd.img-$KVER" ] && install -Dm644 "$SRCDIR/boot/initrd.img-$KVER" "/boot/initrd.img-$KVER" || true
if [ -d "$SRCDIR/boot/dtb-$KVER" ]; then
  mkdir -p "/boot/dtb-$KVER"
  cp -a "$SRCDIR/boot/dtb-$KVER/." "/boot/dtb-$KVER/"
fi

if [ -d "$SRCDIR/lib/modules/$KVER" ]; then
  echo ">> installing modules to /lib/modules/$KVER"
  mkdir -p "/lib/modules/$KVER"
  rsync -a "$SRCDIR/lib/modules/$KVER/" "/lib/modules/$KVER/"
  depmod -a "$KVER"
else
  echo ">> (no lib/modules/$KVER in update; modules left as-is)"
fi

if [ "$KVER" != "$(uname -r)" ]; then
  echo ">> rewriting /boot/grub/grub.cfg for $KVER (sku $SKU)"
  mkdir -p /boot/grub
  cat > /boot/grub/grub.cfg <<EOF
set default=0
set timeout=0
menuentry "Debian" {
    linux /boot/Image-$KVER root=LABEL=rootpart rootwait rw console=tty1 console=ttyS0,115200 earlycon net.ifnames=0 ipv6.disable=1 noresume fsck.fix=yes fsck.repair=yes fbcon=rotate:3
    initrd /boot/initrd.img-$KVER
    devicetree /boot/dtb-$KVER/mt8188-geralt-ciri-$SKU.dtb
}
EOF
else
  echo ">> kver unchanged; grub.cfg left as-is"
fi

echo
echo "done. reboot to load the new kernel:  reboot"

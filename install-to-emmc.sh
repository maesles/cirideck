#!/usr/bin/env bash
# Install Debian to the Duet 11's internal eMMC.
#
# RUN THIS ON THE DEVICE — boot the USB image first (depthcharge / Ctrl+U), then
# run this script from that running Debian. It repartitions the internal eMMC,
# copies the running system onto it, and writes the grub.cfg that u-root
# (the LinuxBoot payload) will kexec after coreboot is flashed.
#
# Needs on the device: gdisk (sgdisk), parted (partprobe), e2fsprogs, rsync.

set -euo pipefail

EMMC="${EMMC:-/dev/mmcblk0}"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
[ -b "$EMMC" ] || { echo "error: $EMMC not found" >&2; exit 1; }
for t in sgdisk partprobe mkfs.ext4 rsync; do
  command -v "$t" >/dev/null 2>&1 || { echo "error: $t not found — apt install gdisk parted e2fsprogs rsync" >&2; exit 1; }
done

echo "WARNING: this DESTROYS all data on $EMMC (the internal eMMC, i.e. ChromeOS)."
read -r -p "Type 'emmc' to confirm: " c
[ "$c" = emmc ] || { echo "aborted" >&2; exit 1; }

# 1. partition: one GPT ext4 partition, LABEL=rootpart
echo ">> partitioning $EMMC"
sgdisk -Z "$EMMC"
sgdisk -n 1:2048:0 -t 1:8300 -c 1:root "$EMMC"
partprobe "$EMMC" 2>/dev/null || true

# 2. filesystem
echo ">> mkfs"
mkfs.ext4 -L rootpart -O '^has_journal' -m 2 "${EMMC}p1"

# 3. mount + copy the running system
MNT="$(mktemp -d)"
mount "${EMMC}p1" "$MNT"
echo ">> copying the running system onto the eMMC (this takes a minute) ..."
rsync -aHAXx \
  --exclude=/dev --exclude=/proc --exclude=/sys --exclude=/run \
  --exclude=/tmp --exclude=/mnt --exclude=/lost+found \
  / "$MNT/"
mkdir -p "$MNT"/{dev,proc,sys,run,tmp,mnt}

# 4. detect kernel version + SKU
KVER="$(ls /boot/Image-* 2>/dev/null | sed 's/.*Image-//' | sort -u | tail -1)"
SKU="$(tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null | grep -o 'sku[0-9]' | head -1)"
[ -n "$KVER" ] || { echo "error: no /boot/Image-* found" >&2; exit 1; }
if [ -z "$SKU" ]; then
  echo "warning: could not detect SKU from /proc/device-tree/compatible; defaulting to sku0" >&2
  SKU="sku0"
fi
echo "kernel: $KVER   sku: $SKU"

# 5. write grub.cfg (parsed by u-root's boot command, which kexecs these)
mkdir -p "$MNT/boot/grub"
cat > "$MNT/boot/grub/grub.cfg" <<EOF
set default=0
set timeout=0
menuentry "Debian" {
    linux /boot/Image-$KVER root=LABEL=rootpart rootwait rw console=tty1 console=ttyS0,115200 earlycon net.ifnames=0 ipv6.disable=1 noresume fsck.fix=yes fsck.repair=yes fbcon=rotate:3
    initrd /boot/initrd.img-$KVER
    devicetree /boot/dtb-$KVER/mt8188-geralt-ciri-$SKU.dtb
}
EOF

# 6. fstab
cat > "$MNT/etc/fstab" <<EOF
LABEL=rootpart / ext4 defaults,noatime,nodiratime,errors=remount-ro 0 1
EOF

umount "$MNT"
rmdir "$MNT"

echo
echo "done. The eMMC now has Debian + /boot + grub.cfg."
echo "Once coreboot is flashed, the device will boot: coreboot -> LinuxBoot -> kexec -> Debian."

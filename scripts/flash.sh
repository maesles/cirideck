#!/usr/bin/env bash
set -euo pipefail

# Flash ciri-debian.img to a USB/SD card with safe device selection.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-$ROOT/ciri-debian.img}"
DEV="${DEV:-}"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
[ -f "$IMAGE" ] || { echo "error: $IMAGE not found — run assemble-image.sh first" >&2; exit 1; }

echo "Image: $IMAGE ($(du -h "$IMAGE" | cut -f1))"
echo
echo "Disks (RM=1 means removable — your USB/SD):"
lsblk -d -p -o NAME,SIZE,MODEL,RM

if [ -z "$DEV" ]; then
  echo
  read -r -p "Device to write (e.g. /dev/sda)? " DEV
fi

[ -b "$DEV" ] || { echo "error: $DEV is not a block device" >&2; exit 1; }

if lsblk -no MOUNTPOINTS "$DEV" | grep -q .; then
  echo "error: $DEV has mounted partitions — unmount them first" >&2
  exit 1
fi

echo
echo "WARNING: this will DESTROY all data on $DEV"
read -r -p "Type the device name (e.g. sda) to confirm: " CONFIRM
[ "$CONFIRM" = "${DEV#/dev/}" ] || { echo "aborted" >&2; exit 1; }

echo ">> writing ..."
dd if="$IMAGE" of="$DEV" bs=4M status=progress conv=fsync
sync

echo
echo "done. Insert into the Duet, power on to the 'OS verification is OFF' screen,"
echo "and press Ctrl+U."

#!/usr/bin/env bash
# Flash a coreboot image onto a running writerdeck over SSH, from Debian
# itself: the AP flash is /dev/mtd0 (mtk-spi-nor) and flashrom writes it
# through linux_mtd. Needs write protection off (CCD "wp false" + "wp false
# atboot", done once at the first flash with the SuzyQable); the script
# checks.
#
#   scripts/flash-over-ssh.sh writer@deck [image]   # default out/coreboot-vpd.rom
#
# 1. reads the whole chip twice on the deck, checks the reads match, that
#    write protection is off and that the image has the chip's flash map;
#    copies that read to backups/flash-<stamp>.rom
# 2. writes only BOOTBLOCK and COREBOOT (RO_VPD, RW_VPD and RW_MRC_CACHE stay
#    as they are on the chip); flashrom verifies what it wrote
#
# sudo asks for the deck's password in each step. Recovery if the deck no
# longer boots: SuzyQable + `flashrom -p raiden_debug_spi:target=AP -w <the backup>`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST="${1:?usage: $0 user@host [image]}"
IMAGE="${2:-$ROOT/out/coreboot-vpd.rom}"
REMOTE=/tmp/writerdeck-flash

[ -f "$IMAGE" ] || { echo "error: $IMAGE not found" >&2; exit 1; }
[ "$(wc -c < "$IMAGE")" -eq 8388608 ] || { echo "error: $IMAGE is not an 8 MiB image" >&2; exit 1; }

echo ">> copying $(basename "$IMAGE") to $HOST ..."
ssh "$HOST" "mkdir -p $REMOTE && cat > $REMOTE/new.rom" < "$IMAGE"

echo ">> [1/2] backup + checks (sudo on the deck) ..."
ssh -t "$HOST" "sudo sh -euc '
  cd $REMOTE
  grep -q \"^mtd0: 00800000\" /proc/mtd || { echo \"no 8 MiB /dev/mtd0\" >&2; exit 1; }
  command -v flashrom >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq flashrom
  flashrom -p linux_mtd:dev=0 --wp-status 2>&1 | grep -q \"Protection mode: disabled\" \
    || { echo \"write protection is not disabled\" >&2; exit 1; }
  cat /dev/mtd0ro > backup.rom; cat /dev/mtd0ro > backup2.rom
  cmp -s backup.rom backup2.rom || { echo \"two reads of the chip differ\" >&2; exit 1; }
  rm backup2.rom; chmod 644 backup.rom
  # FMAP: the 4 KiB right after the 128 KiB bootblock in this layout
  dd if=backup.rom bs=4096 skip=32 count=1 status=none > fmap.chip
  dd if=new.rom bs=4096 skip=32 count=1 status=none > fmap.new
  cmp -s fmap.chip fmap.new || { echo \"the image has a different flash map; flash the whole chip by hand\" >&2; exit 1; }
'"

BACKUP="$ROOT/backups/flash-$(date +%Y%m%d-%H%M%S).rom"
mkdir -p "$ROOT/backups"
ssh "$HOST" "cat $REMOTE/backup.rom" > "$BACKUP"
[ "$(wc -c < "$BACKUP")" -eq 8388608 ] || { echo "error: short backup copy" >&2; exit 1; }
echo ">> chip backed up to ${BACKUP#$ROOT/}"

echo ">> [2/2] writing BOOTBLOCK + COREBOOT (keep the deck on power; don't interrupt) ..."
ssh -t "$HOST" "sudo flashrom -p linux_mtd:dev=0 --fmap-file $REMOTE/new.rom -i BOOTBLOCK -i COREBOOT -w $REMOTE/new.rom"

echo
echo "done. Reboot the deck to run the new firmware. Backup: ${BACKUP#$ROOT/}"

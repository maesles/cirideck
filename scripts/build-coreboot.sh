#!/usr/bin/env bash
set -euo pipefail

# Prepare a coreboot build for the Lenovo Duet 11 (ciri / MT8188, board "geralt").
#
# Does the slow, deterministic parts up front so they're ready before the
# SuzyQable arrives: clone coreboot, build the aarch64 cross toolchain, and
# report the current state of the geralt mainboard + LinuxBoot payload.
#
# The final `make menuconfig` (select mb/google/geralt + the LinuxBoot payload)
# is interactive — see coreboot.md for the full build and flash procedure.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CB_DIR="${CB_DIR:-$ROOT/coreboot}"

echo "=== [1/3] clone coreboot ==="
if [ ! -d "$CB_DIR/.git" ]; then
  git clone https://review.coreboot.org/coreboot.git "$CB_DIR"
else
  ( cd "$CB_DIR" && git fetch --all --prune )
fi

echo "=== [2/3] build aarch64 cross toolchain (slow) ==="
cd "$CB_DIR"
make crossgcc-aarch64 CPUS="$(nproc)" BUILD_LANGUAGES=c

echo "=== [3/3] status ==="
if [ -d "$CB_DIR/src/mainboard/google/geralt" ]; then
  echo "OK: mb/google/geralt is present in this coreboot tree."
else
  echo "WARNING: mb/google/geralt not found here."
  echo "  The mainboard change (gerrit 95861) is merged upstream; if your clone is"
  echo "  older, update it, or fetch the change directly:"
  echo "    cd $CB_DIR"
  echo "    git fetch https://review.coreboot.org/coreboot refs/changes/61/95861/6"
  echo "    git cherry-pick FETCH_HEAD"
fi

echo
echo "The LinuxBoot payload (u-root + Linux) changes are tracked under Kopeć's"
echo "gerrit account. Fetch the current set with:"
echo "  curl 'https://review.coreboot.org/changes/?q=owner:michal%40nozomi.space&n=50'"
echo
echo "Next steps (see coreboot.md):"
echo "  1. make menuconfig  -> Mainboard: google/geralt, Payload: LinuxBoot"
echo "  2. make -j\$(nproc)"
echo "  3. build/coreboot.rom is what you flash once the SuzyQable arrives."

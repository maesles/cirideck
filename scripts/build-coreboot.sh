#!/usr/bin/env bash
set -euo pipefail

# Build coreboot + the LinuxBoot payload for the Lenovo Duet 11 (ciri / MT8188,
# board "geralt"). Meant to run in the build container:
#
#   scripts/docker.sh ./scripts/build-coreboot.sh
#
# 1. clone coreboot into $CB_DIR (the payload makefiles find this repo's
#    patches/ at ../../../../patches, so it has to be $ROOT/coreboot)
# 2. on a fresh `writerdeck` branch at $CB_BASE: cherry-pick Kopeć's still
#    unmerged LinuxBoot changes ($CB_GERRIT) and apply
#    patches/coreboot-local-changes.patch (skipped when the branch exists;
#    REFRESH=1 recreates it, discarding local edits in the coreboot tree)
# 3. build the aarch64 cross toolchain (once, slow)
# 4. make defconfig from patches/coreboot.defconfig, then make
# 5. write the RO_VPD from $VPD_ROM (default backups/stock.rom; any full flash
#    backup of this device works) into a copy: out/coreboot-vpd.rom, the image
#    to flash (see coreboot.md)
#
# After changing a payload dtb patch (patches/0*-*.patch) or u-root patch,
# use CLEAN_PAYLOAD=1 to force the payload kernel tree / u-root to rebuild.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CB_DIR="${CB_DIR:-$ROOT/coreboot}"
CB_REPO="${CB_REPO:-https://review.coreboot.org/coreboot.git}"
# coreboot main as of 2026-12-14; the local patch was refreshed against it.
CB_BASE="${CB_BASE:-9891407e3120b3038677369919d158c38550b456}"
# 95858/2 + 95859/2 + 95860/4: FIT source generation, dtbs from the kernel
# source, the MediaTek kernel config. 95860's ref carries the other two as parents.
CB_GERRIT="${CB_GERRIT:-refs/changes/60/95860/4}"
CB_GERRIT_COUNT="${CB_GERRIT_COUNT:-3}"
JOBS="${JOBS:-$(nproc)}"

echo "=== [1/5] coreboot source ==="
if [ ! -d "$CB_DIR/.git" ]; then
  git clone "$CB_REPO" "$CB_DIR"
fi
cd "$CB_DIR"
git config user.name >/dev/null || git config user.name writerdeck
git config user.email >/dev/null || git config user.email writerdeck@localhost

if [ "${REFRESH:-0}" = 1 ] || ! git rev-parse -q --verify refs/heads/writerdeck >/dev/null; then
  echo "=== [2/5] writerdeck branch: $CB_BASE + $CB_GERRIT + local changes ==="
  git cat-file -e "$CB_BASE^{commit}" 2>/dev/null || git fetch origin
  git checkout -q -B writerdeck "$CB_BASE"
  git fetch -q "$CB_REPO" "$CB_GERRIT"
  git cherry-pick "FETCH_HEAD~$CB_GERRIT_COUNT..FETCH_HEAD" >/dev/null
  git apply "$ROOT/patches/coreboot-local-changes.patch"
  git add -A
  git commit -q -m "writerdeck local changes (patches/coreboot-local-changes.patch)"
else
  echo "=== [2/5] writerdeck branch exists ($(git log -1 --format=%h writerdeck)); REFRESH=1 to recreate ==="
  git checkout -q writerdeck
fi
git submodule update --init --checkout -q

echo "=== [3/5] aarch64 cross toolchain ==="
if [ -x util/crossgcc/xgcc/bin/aarch64-elf-gcc ]; then
  echo "already built"
else
  make crossgcc-aarch64 CPUS="$JOBS" BUILD_LANGUAGES=c
fi

echo "=== [4/5] build ==="
if [ "${CLEAN_PAYLOAD:-0}" = 1 ]; then
  rm -rf payloads/external/LinuxBoot/build/kernel-* payloads/external/LinuxBoot/build/dtbs \
         payloads/external/LinuxBoot/build/Image payloads/external/LinuxBoot/build/initramfs* \
         payloads/external/LinuxBoot/build/go payloads/external/LinuxBoot/build/u-root-*
fi
cp "$ROOT/patches/coreboot.defconfig" configs/writerdeck_defconfig
make defconfig KBUILD_DEFCONFIG=configs/writerdeck_defconfig
# The payload must start u-root's boot (grub.cfg on the eMMC) after init;
# otherwise it sits at a u-root shell on serial with a frozen splash.
grep -qx 'CONFIG_LINUXBOOT_UROOT_UINITCMD="boot"' .config \
  || { echo "error: .config doesn't set CONFIG_LINUXBOOT_UROOT_UINITCMD=\"boot\"" >&2; exit 1; }
make -j"$JOBS"

echo "=== [5/5] RO_VPD ==="
mkdir -p "$ROOT/out"
CBFSTOOL="$CB_DIR/build/cbfstool"
# Any full read of this device's flash carries its RO_VPD: the stock dump, or
# a later backup (e.g. read over SSH from /dev/mtd0ro, see coreboot.md).
VPD_ROM="${VPD_ROM:-$ROOT/backups/stock.rom}"
if [ -f "$VPD_ROM" ]; then
  "$CBFSTOOL" "$VPD_ROM" read -r RO_VPD -f "$ROOT/out/ro-vpd.bin"
  cp build/coreboot.rom "$ROOT/out/coreboot-vpd.rom"
  "$CBFSTOOL" "$ROOT/out/coreboot-vpd.rom" write -r RO_VPD -f "$ROOT/out/ro-vpd.bin"
  echo "flash this: out/coreboot-vpd.rom (RO_VPD from ${VPD_ROM#$ROOT/}, sha256 $(sha256sum "$ROOT/out/ro-vpd.bin" | cut -c1-16)…)"
else
  cp build/coreboot.rom "$ROOT/out/coreboot.rom"
  echo "WARNING: $VPD_ROM not found — out/coreboot.rom has NO RO_VPD."
  echo "  Write this device's RO_VPD into it before flashing (coreboot.md, Flashing step 3),"
  echo "  or rerun with VPD_ROM=<a full flash backup>."
fi

#!/usr/bin/env bash
set -euo pipefail

# Build the writerdeck Debian arm64 rootfs for the Duet 11.
#
#   1. debootstrap a minimal base (cached: skipped when the base set is unchanged)
#   2. install the `writerdeck` package from the local apt repo ($APT_REPO_DIR,
#      built by publish-repo.sh) — it pulls in the kernel, ciri-support, the
#      kiosk, NetworkManager, firmware, and the apt source for future updates
#   3. image-only config (writer password, locked root, hostname, resolv.conf)
#
# The local repo is mounted into the chroot as a signed file: source only for
# the install, so the finished rootfs points at the public https repo ($APT_URL).
#
# Requires: debootstrap, qemu-user-static (when run on a non-arm64 host).
# Output:   rootfs/

. "$(dirname "$0")/config.sh"
. "$ROOT/scripts/lib.sh"

ROOTFS_DIR="${ROOTFS_DIR:-$ROOT/rootfs}"
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
FW_CACHE="$ROOT/cache/firmware"
REPO_MNT=/mnt/writerdeck-repo

# Base set for debootstrap --include. Everything else comes in as dependencies
# of the writerdeck package (debootstrap can't resolve virtual packages like
# dbus-system-bus, apt in the chroot can).
INCLUDE="systemd-sysv,sudo,locales,netbase,ifupdown,wget,curl,ca-certificates,vim,initramfs-tools,busybox,kmod,zstd,gdisk,parted,rsync"
EXTRA_PKGS="${EXTRA_PKGS:-writerdeck}"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
command -v debootstrap >/dev/null 2>&1 || { echo "error: install debootstrap" >&2; exit 1; }
[ -f "$APT_REPO_DIR/dists/$SUITE/InRelease" ] || {
  echo "error: no local apt repo at $APT_REPO_DIR — run build-packages.sh + publish-repo.sh first" >&2
  exit 1
}

cleanup_mounts() {
  umount "$ROOTFS_DIR$REPO_MNT" 2>/dev/null || true
  for m in dev/pts dev proc sys; do
    mountpoint -q "$ROOTFS_DIR/$m" 2>/dev/null && umount "$ROOTFS_DIR/$m" 2>/dev/null || true
  done
  umount "$ROOTFS_DIR/test-dev-null" 2>/dev/null || true
}
# Clean up stray bind mounts left by an interrupted run, so rm -rf /
# re-debootstrap aren't blocked by EBUSY.
cleanup_mounts

# ---- 1. base (cached) ----
STAMP="$ROOTFS_DIR/.rootfs-stamp"
WANT_STAMP="$SUITE $INCLUDE"
if [ -f "$ROOTFS_DIR/etc/debian_version" ] && [ "$(cat "$STAMP" 2>/dev/null)" != "$WANT_STAMP" ]; then
  if [ "${FORCE:-0}" != "1" ]; then
    echo "error: existing rootfs was built from a DIFFERENT base set." >&2
    echo "  Remove it with:  rm -rf $ROOTFS_DIR" >&2
    echo "  or rebuild in place with:  FORCE=1 $0" >&2
    exit 1
  fi
  echo ">> FORCE set: removing existing rootfs and rebuilding ..."
  rm -rf "$ROOTFS_DIR"
fi

if [ -f "$ROOTFS_DIR/etc/debian_version" ]; then
  echo ">> base rootfs already built, reusing (packages are still upgraded below) ..."
else
  echo ">> debootstrap stage 1 (${SUITE}, arm64) ..."
  debootstrap --foreign --arch=arm64 --variant=minbase \
    --components=main,non-free-firmware \
    --include="$INCLUDE" \
    "$SUITE" "$ROOTFS_DIR" "$MIRROR"

  HOST_ARCH="$(dpkg --print-architecture)"
  if [ "$HOST_ARCH" != "arm64" ]; then
    echo ">> running second stage under qemu ..."
    command -v qemu-aarch64-static >/dev/null 2>&1 || { echo "error: install qemu-user-static" >&2; exit 1; }
    cp "$(command -v qemu-aarch64-static)" "$ROOTFS_DIR/usr/bin/"
    chroot "$ROOTFS_DIR" /debootstrap/debootstrap --second-stage
  fi
  # the qemu second-stage can leave a stray bind mount at /test-dev-null
  umount "$ROOTFS_DIR/test-dev-null" 2>/dev/null || true
  rm -f "$ROOTFS_DIR/test-dev-null"

  echo "$WANT_STAMP" > "$STAMP"
fi

# qemu helper is removed by assemble-image.sh before shipping; re-add if needed
if [ "$(dpkg --print-architecture)" != "arm64" ] && [ ! -x "$ROOTFS_DIR/usr/bin/qemu-aarch64-static" ]; then
  cp "$(command -v qemu-aarch64-static)" "$ROOTFS_DIR/usr/bin/"
fi

# ---- 2. writerdeck + deps from the local repo ----
# restore cached ChromeOS-only firmware so ciri-support's postinst skips the
# 1.8 GB recovery-image download
if [ -d "$FW_CACHE" ]; then
  echo ">> restoring cached ChromeOS firmware ..."
  mkdir -p "$ROOTFS_DIR/lib/firmware"
  cp -a "$FW_CACHE"/. "$ROOTFS_DIR/lib/firmware/"
fi

echo "nameserver 1.1.1.1" > "$ROOTFS_DIR/etc/resolv.conf"

trap cleanup_mounts EXIT
mkdir -p "$ROOTFS_DIR$REPO_MNT"
mount --bind -o ro "$APT_REPO_DIR" "$ROOTFS_DIR$REPO_MNT"

# Build-time apt sources, passed with -o so the rootfs's own sources (incl. the
# https one from writerdeck-archive-keyring, maybe not live yet) are untouched.
BUILD_APT="$ROOTFS_DIR/tmp/writerdeck-build-apt"
mkdir -p "$BUILD_APT/parts.d"
cat > "$BUILD_APT/sources.list" <<EOF
deb $MIRROR $SUITE main non-free-firmware
deb [signed-by=$REPO_MNT/writerdeck.gpg] file:$REPO_MNT $SUITE $COMPONENT
EOF
APT=(env DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get
     -o Dir::Etc::SourceList=/tmp/writerdeck-build-apt/sources.list
     -o Dir::Etc::SourceParts=/tmp/writerdeck-build-apt/parts.d
     -o Dpkg::Options::=--force-confold)

echo ">> installing $EXTRA_PKGS from the writerdeck repo ..."
chroot_run "$ROOTFS_DIR" "${APT[@]}" update
chroot_run "$ROOTFS_DIR" "${APT[@]}" install -y $EXTRA_PKGS
chroot_run "$ROOTFS_DIR" "${APT[@]}" -y dist-upgrade
chroot_run "$ROOTFS_DIR" "${APT[@]}" clean
rm -rf "$BUILD_APT"

[ -f "$ROOTFS_DIR/etc/apt/sources.list.d/writerdeck.sources" ] || {
  echo "error: writerdeck.sources missing from the rootfs" >&2; exit 1; }
cleanup_mounts
trap - EXIT

# cache the extracted firmware for the next rebuild
echo ">> caching the extracted ChromeOS firmware ..."
mkdir -p "$FW_CACHE/mediatek/mt8188"
for f in himax_i2chid_1002.bin himax_i2chid_1003.bin himax_i2chid_1004.bin; do
  [ -f "$ROOTFS_DIR/lib/firmware/$f" ] && cp -a "$ROOTFS_DIR/lib/firmware/$f" "$FW_CACHE/" || true
done
[ -f "$ROOTFS_DIR/lib/firmware/mediatek/mt8188/scp-dual.img" ] && \
  cp -a "$ROOTFS_DIR/lib/firmware/mediatek/mt8188/scp-dual.img" "$FW_CACHE/mediatek/mt8188/" || true

# ---- 3. image-only config ----
# log in as writer/writer (the writerdeck postinst creates the user); root has
# no password, so admin goes through sudo
chroot "$ROOTFS_DIR" sh -c 'echo "writer:writer" | chpasswd'
chroot "$ROOTFS_DIR" passwd -l root
echo "ciri" > "$ROOTFS_DIR/etc/hostname"

echo "done -> $ROOTFS_DIR"

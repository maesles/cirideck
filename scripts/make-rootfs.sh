#!/usr/bin/env bash
set -euo pipefail

# Build a minimal Debian arm64 rootfs (debootstrap) for the Duet 11.
#
# The base packages come from debootstrap. The MT7921 firmware + the network
# stack are installed *afterwards* via apt inside the chroot, because debootstrap
# --include cannot resolve virtual packages (e.g. dbus-system-bus) that
# NetworkManager depends on. apt in the chroot resolves everything correctly.
#
# Requires: debootstrap, qemu-user-static (when run on a non-arm64 host).
# Output:   rootfs/

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/lib.sh"

ROOTFS_DIR="${ROOTFS_DIR:-$PWD/rootfs}"
DISTRO="${DISTRO:-trixie}"          # trixie = current stable; has firmware-mediatek
MIRROR="${MIRROR:-http://deb.debian.org/debian}"

# Base (debootstrap --include) and extra (installed later via apt) package sets.
INCLUDE="systemd-sysv,sudo,locales,netbase,ifupdown,wget,curl,ca-certificates,vim,initramfs-tools,busybox,kmod,zstd,gdisk,parted,rsync"
EXTRA_PKGS="firmware-mediatek dbus network-manager wpasupplicant iw cage foot wordgrinder fonts-dejavu-core openssh-server systemd-timesyncd wlr-randr"

if [ "$(id -u)" -ne 0 ]; then echo "error: run as root" >&2; exit 1; fi
command -v debootstrap >/dev/null 2>&1 || { echo "error: install debootstrap" >&2; exit 1; }

# Clean up stray bind mounts left by an interrupted run (chroot_run or the qemu
# second-stage), so rm -rf / re-debootstrap aren't blocked by EBUSY.
for m in dev/pts dev proc sys; do
  mountpoint -q "$ROOTFS_DIR/$m" 2>/dev/null && umount "$ROOTFS_DIR/$m" 2>/dev/null || true
done
umount "$ROOTFS_DIR/test-dev-null" 2>/dev/null || true

# Resume logic: only skip when the full package set is unchanged.
STAMP="$ROOTFS_DIR/.rootfs-stamp"
if [ -f "$ROOTFS_DIR/etc/debian_version" ]; then
  if [ "$(cat "$STAMP" 2>/dev/null)" = "$DISTRO $INCLUDE $EXTRA_PKGS" ]; then
    echo ">> rootfs already built with this package set, skipping ..."
    exit 0
  fi
  if [ "${FORCE:-0}" != "1" ]; then
    echo "error: existing rootfs was built with a DIFFERENT package set (distro/include/extra changed)." >&2
    echo "  Remove it with:  rm -rf $ROOTFS_DIR" >&2
    echo "  or rebuild in place with:  FORCE=1 $0" >&2
    exit 1
  fi
  echo ">> FORCE set: removing existing rootfs and rebuilding ..."
  rm -rf "$ROOTFS_DIR"
fi

echo ">> debootstrap stage 1 (${DISTRO}, arm64) ..."
debootstrap --foreign --arch=arm64 --variant=minbase \
  --components=main,non-free-firmware \
  --include="$INCLUDE" \
  "$DISTRO" "$ROOTFS_DIR" "$MIRROR"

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

echo ">> base config ..."
chroot "$ROOTFS_DIR" sh -c 'echo "root:root" | chpasswd'
echo "ciri" > "$ROOTFS_DIR/etc/hostname"
echo "nameserver 1.1.1.1" > "$ROOTFS_DIR/etc/resolv.conf"

echo ">> installing firmware + network stack + writerdeck kiosk via apt ..."
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get update
chroot_run "$ROOTFS_DIR" /usr/bin/apt-get install -y $EXTRA_PKGS

# writerdeck kiosk: launcher, terminal shell-escape, tty1 autologin, profile hook
install -Dm755 "$ROOT/files/writerdeck" "$ROOTFS_DIR/usr/local/bin/writerdeck"
install -Dm755 "$ROOT/files/writerdeck-shell" "$ROOTFS_DIR/usr/local/bin/writerdeck-shell"
install -Dm644 "$ROOT/files/writerdeck.default" "$ROOTFS_DIR/etc/default/writerdeck"
install -Dm644 "$ROOT/files/autologin.conf" "$ROOTFS_DIR/etc/systemd/system/getty@tty1.service.d/autologin.conf"
cat "$ROOT/files/root-profile" >> "$ROOTFS_DIR/root/.profile"

# ssh + time sync: allow root ssh login (password "root") and enable the services
mkdir -p "$ROOTFS_DIR/etc/ssh/sshd_config.d"
echo "PermitRootLogin yes" > "$ROOTFS_DIR/etc/ssh/sshd_config.d/99-root-login.conf"
systemctl --root="$ROOTFS_DIR" enable ssh systemd-timesyncd 2>/dev/null || true

# escape hatches: getty on tty2-6 (VT) and ttyS0 (serial console via SuzyQable)
mkdir -p "$ROOTFS_DIR/etc/systemd/system/getty.target.wants"
for t in 2 3 4 5 6; do
  ln -sf /usr/lib/systemd/system/getty@.service "$ROOTFS_DIR/etc/systemd/system/getty.target.wants/getty@tty$t.service"
done
ln -sf /usr/lib/systemd/system/serial-getty@.service "$ROOTFS_DIR/etc/systemd/system/getty.target.wants/serial-getty@ttyS0.service"

echo "$DISTRO $INCLUDE $EXTRA_PKGS" > "$STAMP"

echo "done -> $ROOTFS_DIR"

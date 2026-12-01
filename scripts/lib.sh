#!/usr/bin/env bash

# Shared helpers for the ciri build scripts.

# Run a command inside a chroot with /proc /sys /dev mounted so that apt,
# update-initramfs, etc. work. Usage: chroot_run <rootfs> <cmd...>
chroot_run() {
  local rootfs="$1"; shift
  local m
  for m in proc sys dev dev/pts; do
    mountpoint -q "$rootfs/$m" 2>/dev/null || mount -o bind "/$m" "$rootfs/$m" 2>/dev/null || true
  done
  chroot "$rootfs" "$@"
  local rc=$?
  for m in dev/pts dev sys proc; do
    mountpoint -q "$rootfs/$m" 2>/dev/null && umount "$rootfs/$m" 2>/dev/null || true
  done
  return $rc
}

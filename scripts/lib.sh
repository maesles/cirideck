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

# Build a binary .deb from a packaging/<name>/ dir:
#   <dir>/root/...           files installed as-is (symlinks preserved)
#   <dir>/DEBIAN/control.in  control template (@VERSION@, @MAINTAINER@, @APT_URL@, @KEY@ ...)
#   <dir>/DEBIAN/{preinst,postinst,prerm,postrm}  optional maintainer scripts
# Every regular file under etc/ becomes a conffile.
# Usage: build_deb <dir> <version> <outdir> [KEY=value ...]
build_deb() {
  local dir="$1" version="$2" outdir="$3"; shift 3
  local stage name arch kv s
  stage="$(mktemp -d)"
  [ -d "$dir/root" ] && cp -a "$dir/root/." "$stage/"
  mkdir -p "$stage/DEBIAN"

  local sedargs=(-e "s|@VERSION@|$version|g"
                 -e "s|@MAINTAINER@|${MAINTAINER:-writerdeck <writerdeck@localhost>}|g"
                 -e "s|@APT_URL@|${APT_URL:-}|g")
  for kv in "$@"; do sedargs+=(-e "s|@${kv%%=*}@|${kv#*=}|g"); done
  sed "${sedargs[@]}" "$dir/DEBIAN/control.in" > "$stage/DEBIAN/control"
  if grep -q '@[A-Z_]*@' "$stage/DEBIAN/control"; then
    echo "error: unsubstituted placeholder in $dir/DEBIAN/control.in" >&2
    rm -rf "$stage"; return 1
  fi

  for s in preinst postinst prerm postrm; do
    [ -f "$dir/DEBIAN/$s" ] && install -m755 "$dir/DEBIAN/$s" "$stage/DEBIAN/$s"
  done
  if [ -d "$stage/etc" ]; then
    (cd "$stage" && find etc -type f | sort | sed 's|^|/|') > "$stage/DEBIAN/conffiles"
    [ -s "$stage/DEBIAN/conffiles" ] || rm -f "$stage/DEBIAN/conffiles"
  fi
  echo "Installed-Size: $(du -sk --exclude=DEBIAN "$stage" | cut -f1)" >> "$stage/DEBIAN/control"

  name="$(sed -n 's/^Package: //p' "$stage/DEBIAN/control")"
  arch="$(sed -n 's/^Architecture: //p' "$stage/DEBIAN/control")"
  mkdir -p "$outdir"
  dpkg-deb --root-owner-group -Zxz --build "$stage" "$outdir/${name}_${version}_${arch}.deb"
  rm -rf "$stage"
}

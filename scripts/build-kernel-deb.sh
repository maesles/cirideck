#!/usr/bin/env bash
# Build the ciri-full kernel as Debian .debs, plus the linux-image-ciri
# metapackage that tracks it. Output goes to $OUT (default out/debs):
#
#   linux-image-<kver>_<kver>-<stamp>_arm64.deb    kernel (Image.gz) + modules + dtbs
#   linux-image-ciri_<kver>-<stamp>_arm64.deb      metapackage -> the above
#
# The package version carries a UTC build stamp, so rebuilding the same kver
# (e.g. a config-only fix) still upgrades on the device. Modules are stripped
# to keep the image .deb under GitHub's 100 MB file limit. linux-libc-dev is
# not shipped (it would shadow Debian's), nor are -dbg and linux-headers (no
# out-of-tree modules here; building headers would need arm64 libssl-dev).
#
# On the device, writerdeck's /etc/kernel/postinst.d/zz-u-root-grub regenerates
# the u-root /boot/grub/grub.cfg on install.
#
# Requires (in a Debian build container): dpkg-dev debhelper
# plus the usual aarch64 toolchain + build deps.
set -euo pipefail

. "$(dirname "$0")/config.sh"
. "$ROOT/scripts/lib.sh"

KERNEL_DIR="${KERNEL_DIR:-$ROOT/linux}"
JOBS="${JOBS:-$(nproc)}"

if ! command -v dpkg-buildpackage >/dev/null 2>&1; then
  echo "error: dpkg-buildpackage not found — apt install dpkg-dev debhelper" >&2
  exit 1
fi

# 1. Configure + build the kernel (applies the -e flags in build-kernel.sh).
KERNEL_DIR="$KERNEL_DIR" "$ROOT/scripts/build-kernel.sh"

# 2. Package as binary .debs.
cd "$KERNEL_DIR"
export ARCH=arm64
export CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
# set, even empty: see build-kernel.sh (otherwise the release gets a "+")
export LOCALVERSION=
KVER="$(make -s kernelrelease)"
case "$KVER" in
  *-dirty|*+) echo "error: kernel release $KVER isn't clean (see build-kernel.sh)" >&2; exit 1 ;;
esac
KPKGVER="${KVER}-${BUILD_STAMP}"

# bindeb-pkg writes into the parent dir; clear stale debs for this kver first
rm -f ../linux-*_"${KPKGVER}"_arm64.deb
make -j"$JOBS" \
  KDEB_PKGVERSION="$KPKGVER" \
  INSTALL_MOD_STRIP=1 \
  KDEB_CHANGELOG_DIST="$SUITE" \
  DEB_BUILD_PROFILES="pkg.linux-upstream.nokerneldbg pkg.linux-upstream.nokernelheaders" \
  bindeb-pkg

mkdir -p "$OUT"
for p in linux-image; do
  f="../${p}-${KVER}_${KPKGVER}_arm64.deb"
  [ -f "$f" ] || { echo "error: expected $f was not built" >&2; exit 1; }
  mv "$f" "$OUT/"
done
rm -f ../linux-headers-"${KVER}"_"${KPKGVER}"_arm64.deb ../linux-libc-dev_"${KPKGVER}"_arm64.deb ../linux-image-"${KVER}"-dbg_"${KPKGVER}"_arm64.deb \
      ../linux-upstream_"${KPKGVER}"_arm64.{buildinfo,changes}

# 3. linux-image-ciri metapackage. Its control.in prefixes the version with
# epoch 1: a release published at 7.3.0-rc4-gb8f841230b16-dirty-<stamp>
# sorts above every clean version of that kernel, and the epoch keeps the
# metapackage upgradable past it.
build_deb "$ROOT/packaging/linux-image-ciri" "$KPKGVER" "$OUT" \
  KVER="$KVER" KPKGVER="$KPKGVER"

echo
echo "done. kernel $KVER packaged as $KPKGVER in $OUT"

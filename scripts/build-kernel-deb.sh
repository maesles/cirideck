#!/usr/bin/env bash
# Build the ciri-full kernel as Debian binary .deb packages.
#
# Produces (in the kernel source dir or its parent):
#   linux-image-<kver>_<kver>-1_arm64.deb    kernel Image + modules + dtbs
#   linux-headers-<kver>_<kver>-1_arm64.deb  headers (for out-of-tree modules)
#   linux-libc-dev-<kver>_<kver>-1_arm64.deb libc headers
#
# The .deb installs the kernel to /boot/vmlinuz-<kver>, the dtbs to
# /usr/lib/linux-image-<kver>/, and the modules to /lib/modules/<kver>/.
# On the device, install with:  dpkg -i linux-image-<kver>_*_arm64.deb
# (a hook at /etc/kernel/postinst.d/zz-u-root-grub regenerates the u-root
#  /boot/grub/grub.cfg — see files/u-root-kernel-hook).
#
# Requires (in the kernel-build-deb / cb-root container): dpkg-dev debhelper
# plus the usual aarch64 toolchain + build deps.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KERNEL_DIR="${KERNEL_DIR:-$ROOT/linux}"
JOBS="${JOBS:-$(nproc)}"

if ! command -v dpkg-buildpackage >/dev/null 2>&1; then
  echo "error: dpkg-buildpackage not found — apt install dpkg-dev debhelper" >&2
  exit 1
fi

# 1. Configure + build the kernel (applies the -e flags in build-kernel.sh).
"$ROOT/scripts/build-kernel.sh"

# 2. Package as a binary .deb (bindeb-pkg = binary only; deb-pkg also builds source).
cd "$KERNEL_DIR"
export ARCH=arm64
export CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
make -j"$JOBS" bindeb-pkg

echo
echo "done. Look for the .deb packages here:"
ls -la ./*.deb ../*.deb 2>/dev/null || true

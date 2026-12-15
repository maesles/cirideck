#!/usr/bin/env bash
# Run a command (default: an interactive shell) in the writerdeck build
# container, building its image first if needed.
#
#   scripts/docker.sh                          # shell in /work
#   scripts/docker.sh make packages-nok        # any make target
#   scripts/docker.sh ./scripts/build-coreboot.sh
#
# The repo is bind-mounted at /work. coreboot/, linux/, ciri-mainline/ and
# rootfs/ live on named Docker volumes instead: the kernel trees need a
# case-sensitive filesystem (macOS's isn't), the debootstrapped rootfs needs
# device nodes and ownership, and volumes are much faster than bind mounts on
# Docker Desktop. `docker volume rm cirideck-<name>` to start one over.
#
# --privileged: make image/flash need loop devices and mounts.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${CIRIDECK_IMAGE:-cirideck-build}"

if [ "${REBUILD:-0}" = 1 ] || ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  docker build -t "$IMAGE" "$ROOT/docker"
fi

tty=()
[ -t 0 ] && [ -t 1 ] && tty=(-it)

vols=()
for d in coreboot linux ciri-mainline rootfs; do
  vols+=(-v "cirideck-$d:/work/$d")
done
# Go module/toolchain and build caches (u-root pulls its own Go toolchain)
vols+=(-v cirideck-gocache:/root/go -v cirideck-cache:/root/.cache)

exec docker run --rm ${tty[@]+"${tty[@]}"} --privileged \
  -v "$ROOT:/work" "${vols[@]}" \
  -e SUDO= -e JOBS -e BUILD_STAMP \
  -w /work "$IMAGE" "${@:-bash}"

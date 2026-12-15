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
# Docker Desktop. `docker volume rm cirideck-<name>` (or `podman volume rm`) to
# start one over.
#
# --privileged: make image needs mounts, chroot and device nodes; make flash
# needs the target disk.
#
# Engine: docker if installed, else podman; CONTAINER_ENGINE overrides, e.g.
# CONTAINER_ENGINE=podman. Rootless podman builds the kernel, coreboot and
# packages, but make image (debootstrap creates device nodes) and make flash
# (raw disk access) need root: CONTAINER_ENGINE="sudo podman". Rootless and rootful
# podman keep separate images and volumes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${CIRIDECK_IMAGE:-cirideck-build}"

if [ -n "${CONTAINER_ENGINE:-}" ]; then
  read -ra engine <<<"$CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  engine=(docker)
elif command -v podman >/dev/null 2>&1; then
  engine=(podman)
else
  echo "docker.sh: neither docker nor podman is installed" >&2
  exit 1
fi

if [ "${REBUILD:-0}" = 1 ] || ! "${engine[@]}" image inspect "$IMAGE" >/dev/null 2>&1; then
  "${engine[@]}" build -t "$IMAGE" "$ROOT/docker"
fi

tty=()
[ -t 0 ] && [ -t 1 ] && tty=(-it)

# podman mounts named volumes nosuid,nodev, which breaks the debootstrapped
# rootfs (its /dev/null can't be opened); docker doesn't, and rejects these.
vopt=
case "${engine[*]}" in *podman*) vopt=:dev,suid ;; esac

vols=()
for d in coreboot linux ciri-mainline rootfs; do
  vols+=(-v "cirideck-$d:/work/$d$vopt")
done
# Go module/toolchain and build caches (u-root pulls its own Go toolchain)
vols+=(-v cirideck-gocache:/root/go -v cirideck-cache:/root/.cache)

exec "${engine[@]}" run --rm ${tty[@]+"${tty[@]}"} --privileged \
  -v "$ROOT:/work" "${vols[@]}" \
  -e SUDO= -e JOBS -e BUILD_STAMP \
  -w /work "$IMAGE" "${@:-bash}"

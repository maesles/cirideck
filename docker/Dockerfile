# writerdeck build container: Debian trixie with everything `make deps` lists,
# plus what coreboot + the LinuxBoot payload (u-root) need.
#
# Use it through scripts/docker.sh (or `make docker`), which mounts the repo at
# /work and keeps the big trees (coreboot/, linux/, ciri-mainline/, rootfs/)
# on case-sensitive Docker volumes.
FROM debian:trixie

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    # On an arm64 host the native gcc already ships aarch64-linux-gnu-* names,
    # so CROSS_COMPILE=aarch64-linux-gnu- works; elsewhere use the cross gcc.
    if [ "$arch" = arm64 ]; then cross="gcc g++"; else cross="gcc-aarch64-linux-gnu qemu-user-static"; fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      $cross \
      build-essential bc bison flex libssl-dev libelf-dev libdw-dev python3 cpio kmod rsync \
      dpkg-dev debhelper fakeroot \
      reprepro gnupg git debootstrap \
      vboot-kernel-utils cgpt u-boot-tools xz-utils gdisk e2fsprogs jq curl \
      ca-certificates wget m4 zlib1g-dev libncurses-dev pkg-config patch file \
      bzip2 unzip zstd device-tree-compiler golang-go dosfstools parted \
      udev sudo less vim-tiny; \
    rm -rf /var/lib/apt/lists/*; \
    git config --system --add safe.directory '*'

WORKDIR /work
CMD ["bash"]

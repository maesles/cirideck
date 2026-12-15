# writerdeck build entry points. Config: scripts/config.sh (override in config.local.sh).
#
#   make keygen         one-time: create the repo signing key + export it to packaging/
#   make packages       build all .debs into out/debs (kernel included)
#   make packages-nok   same, without rebuilding the kernel
#   make repo           import out/debs into the local signed apt repo (apt-repo/)
#   make publish        make repo + commit/push apt-repo/ to GitHub (Pages serves it)
#   make release        packages + publish
#   make image          build ciri-debian.img from the local repo (sudo; run `make packages repo` first)
#   make flash          write ciri-debian.img to a USB/SD card (sudo)
#   make deps           install the Debian build dependencies (sudo, Debian container)
#   make docker         shell in the Docker build container (scripts/docker.sh)

SHELL := /bin/bash
SUDO  ?= sudo

.PHONY: keygen packages packages-nok repo publish release image flash deps docker clean

keygen:
	./scripts/keygen.sh

packages:
	./scripts/build-packages.sh

packages-nok:
	./scripts/build-packages.sh --no-kernel

repo:
	./scripts/publish-repo.sh

publish:
	./scripts/publish-repo.sh --push

release: packages publish

# Packages + repo are built as you (your gpg key); only the rootfs/image step
# needs root.
image:
	$(SUDO) env SKIP_PACKAGES=1 WITH_OBSIDIAN=$(WITH_OBSIDIAN) ./scripts/assemble-image.sh

flash:
	$(SUDO) ./scripts/flash.sh

deps:
	$(SUDO) apt-get install -y \
	  build-essential bc bison flex libssl-dev libelf-dev libdw-dev python3 cpio kmod rsync \
	  gcc-aarch64-linux-gnu dpkg-dev debhelper fakeroot \
	  reprepro gnupg git debootstrap qemu-user-static \
	  vboot-kernel-utils cgpt u-boot-tools xz-utils gdisk e2fsprogs jq curl

docker:
	./scripts/docker.sh

clean:
	rm -rf out

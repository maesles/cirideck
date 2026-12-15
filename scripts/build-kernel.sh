#!/usr/bin/env bash
set -euo pipefail

# Build the ciri-full (mainline) kernel for the Lenovo Duet 11 (ciri / MT8188).
# Source: https://github.com/mkopec/linux (branch ciri-full), v7.3-rc4 + patches.
#
# Outputs:
#   linux/arch/arm64/boot/Image
#   linux/arch/arm64/boot/dts/mediatek/mt8188-geralt-ciri-sku*.dtb

KERNEL_DIR="${KERNEL_DIR:-$PWD/linux}"
# cirideck boot logo (scripts/make-logo.py), replacing Tux
BOOT_LOGO="$(cd "$(dirname "$0")/.." && pwd)/files/logo/boot-logo.ppm"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
JOBS="${JOBS:-$(nproc)}"

# Sanity: need a toolchain
if ! command -v "${CROSS_COMPILE}gcc" >/dev/null 2>&1; then
  echo "error: ${CROSS_COMPILE}gcc not found — install gcc-aarch64-linux-gnu" >&2
  exit 1
fi

# Pin GCC 14: this tree (v7.3-rc4 + Kopeć's patches) builds cleanly with
# gcc-aarch64-linux-gnu 14.2.x (Debian). GCC 15/16 are known to break MediaTek
# builds (see openwrt/openwrt#19469) and were observed to mis-handle the MT8188
# clock/power-domain init at runtime. If ${CROSS_COMPILE}gcc is 15+, warn loudly.
GCC_MAJOR="$(${CROSS_COMPILE}gcc -dumpversion | cut -d. -f1)"
if [ "${GCC_MAJOR:-0}" -ge 15 ]; then
  echo "warning: ${CROSS_COMPILE}gcc is GCC ${GCC_MAJOR}; GCC 14.2.x is recommended for this tree" >&2
fi

if [ ! -d "$KERNEL_DIR/.git" ]; then
  echo ">> cloning ciri-full kernel ..."
  git clone -b ciri-full https://github.com/mkopec/linux.git "$KERNEL_DIR"
fi

cd "$KERNEL_DIR"

# The device-tree patches in patches/ were written for the LinuxBoot payload,
# but u-root boots Debian with this kernel's dtb (u-root-0002), so they belong
# here too. Most are ciri-full commits already in the tree; apply the rest
# (0002, panel rails boot-on: without it the panel blanks as the regulators
# probe). Idempotent: an applied patch reverse-applies and is skipped.
PATCH_DIR="$(cd "$(dirname "$0")/.." && pwd)/patches"
for p in "$PATCH_DIR"/0*-*.patch; do
  if git apply --check -R "$p" 2>/dev/null; then
    continue
  elif git apply --check "$p" 2>/dev/null; then
    echo ">> applying $(basename "$p")"
    git apply "$p"
  else
    # 0001 (WiFi/BT) is a backport of ciri-full's e29e68bc2e14, so it neither
    # applies nor reverse-applies here.
    echo ">> skipping $(basename "$p"): doesn't apply (an equivalent change is in the tree?)"
  fi
done

export ARCH=arm64
export CROSS_COMPILE
# Release string: <version>-g<12-char ciri-full commit>, as CONFIG_LOCALVERSION
# rather than LOCALVERSION_AUTO, which appends -dirty for the patches applied
# above and so renames the package. The patches are tracked by this repo's
# commit (the package version stamp). LOCALVERSION must be set, even empty, or
# setlocalversion appends "+"; build-kernel-deb.sh exports it too.
export LOCALVERSION=
KERNEL_LOCALVERSION="-g$(git rev-parse --short=12 HEAD)"

echo ">> configuring ..."
# The MT7921 WiFi stack is modular: a built-in driver requests its firmware
# before the rootfs is mounted, which breaks the no-initramfs boot entry (see
# the u-root grub hook) and puts the firmware load on the initramfs's udev
# settle. As a module it loads from the rootfs.
# GPIO_SHARED_PROXY built in: the touchscreen and the panel share GPIO 25
# (display reset / panel enable), which goes through the shared-GPIO proxy. As a
# module (the default) it only loads from the rootfs, so the panel probe defers,
# the display binds after clk/genpd "unused" cleanup has cut the clocks and power
# domains coreboot left on for the splash, and the system hangs.
make defconfig
./scripts/config \
  -e CONFIG_DRM_PANFROST \
  -e CONFIG_DRM_PANEL_HIMAX_HX83102 \
  -e CONFIG_I2C_HID_OF \
  -e CONFIG_SND_SOC_MT8188_MT6359 \
  -e CONFIG_SND_SOC_SOF_MT8186 \
  -e CONFIG_VIDEO_MEDIATEK_VCODEC \
  -e CONFIG_VIDEO_MEDIATEK_MDP3 \
  -e CONFIG_RFKILL \
  -e CONFIG_CFG80211 \
  -e CONFIG_MAC80211 \
  -m CONFIG_MT76_CORE \
  -m CONFIG_MT76_CONNAC_LIB \
  -m CONFIG_MT792x_LIB \
  -m CONFIG_MT7921_COMMON \
  -m CONFIG_MT7921E \
  -e CONFIG_PCIE_MEDIATEK_GEN3 \
  -e CONFIG_PHY_MTK_PCIE \
  -e CONFIG_POWER_SEQUENCING_PCIE_M2 \
  -e CONFIG_PCI_PWRCTRL_PWRSEQ \
  -e CONFIG_FRAMEBUFFER_CONSOLE_ROTATION \
  -e CONFIG_GOOGLE_COREBOOT_TABLE \
  -e CONFIG_GOOGLE_VPD \
  -e CONFIG_MTK_MMSYS \
  -e CONFIG_MTK_CMDQ \
  -e CONFIG_MTK_CMDQ_MBOX \
  -e CONFIG_DRM \
  -e CONFIG_DRM_MEDIATEK \
  -e CONFIG_DRM_MEDIATEK_DP \
  -e CONFIG_PHY_MTK_MIPI_DSI \
  -e CONFIG_PHY_MTK_DP \
  -e CONFIG_BACKLIGHT_CLASS_DEVICE \
  -e CONFIG_LCD_CLASS_DEVICE \
  -e CONFIG_BACKLIGHT_PWM \
  -e CONFIG_PWM_MTK_DISP \
  -m CONFIG_HID_HIMAX \
  -e CONFIG_GPIO_SHARED_PROXY \
  -e CONFIG_LOGO \
  -d CONFIG_LOGO_LINUX_MONO \
  -d CONFIG_LOGO_LINUX_VGA16 \
  -e CONFIG_LOGO_LINUX_CLUT224 \
  --set-str CONFIG_LOGO_LINUX_CLUT224_FILE "$BOOT_LOGO" \
  -d CONFIG_LOCALVERSION_AUTO \
  --set-str CONFIG_LOCALVERSION "$KERNEL_LOCALVERSION"
make olddefconfig

echo ">> building (${JOBS} jobs) ..."
make -j"$JOBS"

echo
echo "done."
echo "  Kernel: $PWD/arch/arm64/boot/Image"
echo "  DTBs:   $PWD/arch/arm64/boot/dts/mediatek/mt8188-geralt-ciri-sku*.dtb"

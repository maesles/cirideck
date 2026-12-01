#!/usr/bin/env bash
# Shrink the LinuxBoot payload kernel for the MT8188 (ciri / "geralt").
# Run from inside the coreboot directory.
#
# The stock arm64/defconfig is a generic all-SoC config (every ARM64 SoC + a pile
# of filesystems) and also omits the MT8188 eMMC driver. This strips it down to
# MediaTek + ext4/vfat + eMMC + kexec, and re-enables the eMMC driver.
set -euo pipefail

DEFCONFIG="payloads/external/LinuxBoot/arm64/defconfig"
[ -f "$DEFCONFIG" ] || { echo "error: $DEFCONFIG not found (run from the coreboot dir)" >&2; exit 1; }

# Non-MediaTek SoCs the generic defconfig turns on
ARCHS="SUNXI ALPINE BCM2835 BCM_IPROC BERLIN BRCMSTB EXYNOS LAYERSCAPE LG1K HISI \
MESON MVEBU QCOM REALTEK ROCKCHIP SEATTLE SYNQUACER RENESAS R8A7795 R8A7796 \
R8A77970 R8A77995 STRATIX10 TEGRA SPRD THUNDER THUNDER2 UNIPHIER VEXPRESS XGENE \
ZX ZYNQMP"

# Filesystems the payload doesn't need (root is ext4)
FS="BTRFS_FS XFS_FS F2FS_FS ISO9660_FS NTFS_FS MSDOS_FS"

# Misc bloat
MISC="DEBUG_INFO KALLSYMS_ALL THUNDER_NIC_PF THUNDER_NIC_VF LIQUIDIO LIQUIDIO_VF \
MDIO_OCTEON AQUANTIA_PHY MARVELL_PHY VITESSE_PHY"

for opt in $ARCHS;   do sed -i "/^CONFIG_ARCH_${opt}=y\$/d" "$DEFCONFIG"; done
for opt in $FS;      do sed -i "/^CONFIG_${opt}=y\$/d" "$DEFCONFIG"; done
for opt in $MISC;    do sed -i "/^CONFIG_${opt}=y\$/d" "$DEFCONFIG"; done

# Enable the MT8188 eMMC driver (and its PMIC power dependency, if the kernel
# needs it — coreboot usually powers eMMC, so this may be optional)
grep -q '^CONFIG_MMC_MTK=y$' "$DEFCONFIG" || echo "CONFIG_MMC_MTK=y" >> "$DEFCONFIG"

echo "trimmed $DEFCONFIG"

# Clear the cached kernel build so the new config actually takes effect
rm -rf payloads/external/LinuxBoot/build/kernel-*
echo "cleared cached kernel build"

echo
echo "Rebuild with:  make -j\$(nproc)"

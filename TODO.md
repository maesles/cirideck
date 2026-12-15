# TODO / known issues

## WiFi — RESOLVED (2026-11-29)

- **Root cause:** `kexec_file_load` on arm64 reuses the *payload* kernel's dtb,
  built from mainline 7.3.6, which lacks the `ciri-full` commit `e29e68bc2e14`
  ("Add WiFi/BT as M.2 E-key slot"). No `wlan_pmu`/`wifi-bt-connector` → gpio-145
  never driven → MT7921 unpowered → `PCIe link down, detect.quiet`, `-110`.
- **Fix:** patch the payload dtb with the WiFi nodes (`patches/0001-…-m2-e-key.patch`)
  + build the system kernel's `PCIE_MEDIATEK_GEN3`/`PHY_MTK_PCIE`/
  `POWER_SEQUENCING_PCIE_M2` `=y`. See `coreboot.md` ("The device tree the system
  kernel gets").

## Initramfs "invalid magic" warning

- System kernel logs `Initramfs unpacking failed: invalid magic at start of
  compressed archive` right after the kexec, yet the initramfs scripts still run
  and root mounts fine. Need to confirm the touchscreen (himax) firmware — which
  is bundled in that initrd — actually loaded.
- Likely cause (2026-12-14, unverified on device): u-root appends the grub
  entry's `devicetree` dtb to the end of the initrd, so the kernel finds a dtb
  after the cpio archive. `patches/u-root-0002-*` stops that for the
  `kexec_load` path it switches to, so the warning should go away with the next
  firmware.

## Video decode (SCP)

- `mediatek/mt8188/scp_c0.img` not installed (ChromeOS-only blob). Video
  decode / MDP3 unavailable until it's copied from a recovery image. Camera SCP
  (`scp-dual.img`) is the same situation.

## Camera

- Out-of-tree camsys driver (ChromeOS-only), blocked on MediaTek's upstream
  camera series. Not usable on mainline for now.

## Audio

- Intentionally left untested — wrong mixer/amp values can **damage the
  speakers**. The `ciri-speaker-calibration` service applies the VPD amp
  calibration at boot; don't enable sound until the maintainers bless it.

## Done (previously "Verify-on-device" / screen rotation)

- **WiFi (`wlan0`)** — working. Payload dtb patched with the WiFi power nodes +
  system kernel `PCIE_MEDIATEK_GEN3`/`PHY_MTK_PCIE`/`POWER_SEQUENCING_PCIE_M2` `=y`.
- **Boot chain** works: coreboot → LinuxBoot (u-root menu) → kexec → Debian.
- **grub.cfg / u-root** — u-root reads the eMMC, shows "01. Debian", and kexecs
  the right kernel/initrd/dtb/cmdline. No grub.cfg format issue.
- **SKU auto-detection** — sku0 detected; `mt8188-geralt-ciri-sku0.dtb` selected.
- **MTK PMIC in the payload kernel** — eMMC reachable (HS400, root mounts r/w).
- **Screen rotation** — `fbcon=rotate:3` yields a landscape console (240×75 =
  1920×1200). The "proper" fix (panel orientation in the DRM driver) is still a
  nice-to-have, but the workaround is in place.

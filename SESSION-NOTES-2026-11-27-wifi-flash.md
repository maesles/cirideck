# Session notes — WiFi fix, ownership, coreboot flash prep (2026-11-27, evening)

Continuation of `SESSION-NOTES-2026-11-27.md`. Covers: the WiFi regression and its
real root cause, the rootfs ownership/setuid problem and its fix, VPD verification,
pre-coreboot device verification, and the current write-protect blocker.

---

## 1. WiFi regression → fixed (root cause was NOT the driver)

**Symptom:** `wlan0` existed and the driver + firmware loaded fine, but `nmtui`
showed zero networks.

**Diagnosis chain (over serial, then SSH):**
- `iw dev wlan0 scan` found APs → radio/driver/firmware all OK.
- `nmcli device status` → `wlan0  wifi  unmanaged` (not `disconnected`).
- `nmcli -t -f GENERAL.STATE,GENERAL.REASON,GENERAL.NM-MANAGED device show wlan0`
  → `GENERAL.REASON:69 (The device is unmanaged because the device type is
  unmanaged by default)`.
- `journalctl -u NetworkManager` → the smoking gun:
  ```
  settings: could not load plugin 'ifupdown' ... 'libnm-settings-plugin-ifupdown.so': file must be owned by root
  manager: (wlan0): 'wifi' plugin not available; creating generic device
  ```
- `ls -la /usr/lib/aarch64-linux-gnu/NetworkManager/1.52.1/` → every plugin `.so`
  was owned by uid `1000`, not `root`.

**Root cause:** NetworkManager refuses to load any plugin `.so` not owned by
root (a security check — plugins are dlopen'd into the root process). With the
WiFi device plugin unloadable, NM treats `wlan0` as a *generic* device, which is
"unmanaged by default". The `.so` files weren't root-owned because the image was
built from a rootfs whose files were owned by uid `1000`/`524288`, not `0`.

**Red herring (also found):** `CONFIG_MT7921E` went `=y` → `=m` in the fresh
rebuild (`.config.old` diff). That was a real config regression but NOT the
blocker — the module loaded fine and `wlan0` existed. Still pinned the whole
stack `=y` (see §6) because it matches the prior working build.

---

## 2. Rootfs ownership / setuid — the actual root cause

Empirically verified:

- `distrobox enter debian` runs as **`june` (uid 1000)**, not root.
- `sudo` inside that rootless distrobox → files owned by **uid 524288** on the
  host (subuid map `june:524288:65536` in `/etc/subuid`), NOT real root 0.
- `mke2fs -d` **preserves the source uid verbatim** (tested: a `1000:1000` file
  → `User: 1000` in the image). It does not remap to root.

So *any* rootless-container build lands non-root uid (1000 or 524288) in the
image, which breaks NM's root-ownership check and makes setuid ineffective.

**The Bazzite restore** (user's theory) is a secondary factor: it re-owned the
existing `rootfs` from `524288` down to `1000` and stripped setuid bits. But the
underlying non-root ownership is inherent to rootless builds, not the restore.

**Fix chosen: rootful distrobox.** A `--root` container runs container-root =
host-root (uid 0), so debootstrap writes genuinely `0:0` files with setuid intact.

```sh
distrobox create --root --name cb-root --image docker.io/library/debian:trixie
distrobox enter --root cb-root
# install build deps, then ./scripts/assemble-image.sh as root
```

Caveats: `--root` needs sudo, uses separate podman storage (re-pulls the image),
and the *whole* rootfs build must stay in that one container (mixing rootful +
rootless reintroduces 524288).

I had added a `chown -R 0:0` + `chmod u+s` normalization to `assemble-image.sh`;
reverted it (per user) since the rootful build makes it a no-op.

---

## 3. VPD — structure and how to verify

- The RO_VPD **region** is 32 KiB, but the actual VPD **data** (the `gVpdInfo`
  blob) is **565 bytes**. `/sys/firmware/vpd/ro_raw` exposes the 565-byte blob
  (the coreboot-table `ro_size`), not the 32K region.
- Region layout (from `cbfstool backups/stock.rom read -r RO_VPD`):
  - offset 0: SMBIOS (`_SM_`/`_DMI_` — serial/board strings)
  - offset 1539: `gVpdInfo` blob (565 bytes)
  - remainder: `0xFF` padding
- Calibration keys (all confirmed present on device under `/sys/firmware/vpd/ro/`):
  - speaker amp: `dsm_calib_r0_0`, `dsm_calib_r0_1`, `dsm_calib_temp_0`, `dsm_calib_temp_1`
  - accelerometer: `in_accel_x/y/z_lid_calibbias`
  - gyro: `in_anglvel_x/y/z_lid_calibbias` (115 / 198 / -135)
  - identity: `serial_number`, `mlb_serial_number`, `model_name`, `oem_name`, `region`, `mfg_date`
  - `attested_device_id`, `stable_device_secret_DO_NOT_SHARE`
- Full 32K region sha256 = `e76f89cb9ab3974ed8e8c5b74b4c4b9e98eb68c7f6748a3945c538890c844ba5`
  (byte-identical in `backups/stock.rom` and `coreboot/build/coreboot.rom`).
- 565-byte blob sha256 = `08842bf389e5d840eea6eb718fcca793e51d8df6d90a997694fbad8114e6b2d7`.
- Runtime check: `sha256sum /sys/firmware/vpd/ro_raw` before vs after flash must match.

---

## 4. Pre-coreboot verification (all green, via SSH root@10.0.1.167)

- **eMMC reachable:** `/dev/mmcblk0` + 12 ChromeOS partitions + `boot0`/`boot1`/`rpmb`.
  → `install-to-emmc.sh` works.
- **SKU:** `google,ciri-sku0` (BOE NV110WUM-L60 panel) → correct dtb `mt8188-geralt-ciri-sku0.dtb`.
- **VPD:** all calibration keys present.
- **Kernel:** `7.3.0-rc4-gb8f841230b16`.
- **cmdline:** `… fbcon=rotate:3` (matches the `install-to-emmc.sh` grub.cfg fix).
- **Touchscreen:** `hid-over-i2c 18D1:50FF` + `hid-multitouch` (working).
- **WiFi:** fixed by rootful rebuild.
- `mtdblock0` (8 MiB SPI flash) is exposed as MTD — useful for post-flash VPD readback.

---

## 5. Post-rebuild verification (rootful container) — all green

- `rootfs` ownership `root:root` throughout (was `june:june`).
- setuid restored: 13 files (sudo, su, passwd, chsh, chfn, newgrp, gpasswd, mount,
  umount, dbus-daemon-launch-helper, polkit-agent-helper-1, ssh-keysign, pppd).
- NM plugins `root root`.
- `CONFIG_MT7921E=y` + full mt76/mac80211/cfg80211 stack `=y`.
- KVER consistent (`7.3.0-rc4-gb8f841230b16`), no stale `7.3.0-rc4` module dir.
- Fresh `ciri-debian.img` (3 GiB) + `vmlinux.kpart` + `linux.fit`.

---

## 6. Script changes made

- `scripts/build-kernel.sh`: pinned WiFi stack `=y`
  (RFKILL, CFG80211, MAC80211, MT76_CORE, MT76_CONNAC_LIB, MT792x_LIB,
  MT7921_COMMON, MT7921E).
- `scripts/install-to-emmc.sh`: grub.cfg `linux` cmdline aligned with the working
  kpart cmdline (added `earlycon net.ifnames=0 ipv6.disable=1 noresume
  fsck.fix=yes fsck.repair=yes fbcon=rotate:3`).
- `scripts/assemble-image.sh`: **reverted to original** (no chown/chmod — rootful
  build handles ownership).

---

## 7. Coreboot flash — CURRENT BLOCKER: write-protect override

Pre-flight (all green):
- SuzyQable present: `18d1:504a Google Inc. Ti50`.
- Ti50 responding: RO `0.0.62`, RW `0.23.322`.
- `backups/stock.rom` sha256 `695f4b54e63f0dbc80e02eba606063b05748df61897f6a33579dc42607ad5071`.
- `coreboot/build/coreboot.rom` sha256 `98f5e1688706b22a5e4990e5db4f92a4730d4c149e81665dc0bbc662c388865d`.
- CCD: `State: Opened`, all capabilities `Always` (bitmap `0x3fffff`), `FlashAP` accessible.
- `flashrom -p raiden_debug_spi:target=AP --flash-name` → `W25Q64JW...M` (8 MiB) found; reads work.

**Blocker:** `gsctool -d 18d1:504a -w disable` →
`Error: OverrideWP must be enabled first. Use 'gsctool -I OverrideWP:always'`.

- `-I OverrideWP:always` is a no-op (state already shows `OverrideWP Y Always (IfOpened)`).
- `-a` (any interface) fails — it tries the TPM path (`Problems reading from TPM`); must use `-d 18d1:504a`.
- gsctool `v0.0.1-0e40e71` (built 2026-11-02) is newer than the Ti50 firmware — possible protocol mismatch.
- Possible known Ti50 issue: MrChromebox firmware#883 — WP override blocked on some Ti50 platforms even with CCD open.

Next: figure out the correct WP-override sequence for this Ti50 (older firmware).
Reference: https://docs.mrchromebox.tech/docs/firmware/wp/ (suggests
`gsctool -I AllowUnverifiedRo:always` then `gsctool -w disable` for Ti50).

---

## 8. Access / tools (quick reference)

- Serial console (SuzyQable UARTs, 115200):
  - `/dev/ttyUSB0` = GSC console, `/dev/ttyUSB1` = **AP console**, `/dev/ttyUSB2` = EC console.
- SSH: `root@10.0.1.167`, password `penis` (password auth enabled).
  - pexpect SSH helper: `/tmp/opencode/ssh.py` (forces password auth, skips the passphrase-locked key).
  - serial helpers: `/tmp/opencode/serial.py` (login+run), `diag*.py`, `fix*.py`.
- Device login: `root` / `penis`.
- Host: Fedora (Bazzite), user `june` (uid 1000), subuid map `june:524288:65536`.

---

## 9. Remaining steps (once WP is sorted)

1. `gsctool … -w disable` (or whatever the Ti50 WP sequence is) → verify `-w` shows WP disabled.
2. `./bin/flashrom -p raiden_debug_spi:target=AP -w coreboot/build/coreboot.rom`.
3. Reboot → serial: coreboot → LinuxBoot (payload kernel + u-root) → kexec → Debian from eMMC.
4. Verify: `uname -r`, `mount | grep ' / '` → `LABEL=rootpart`, `sha256sum
   /sys/firmware/vpd/ro_raw` unchanged, `dmesg | grep -i hx83102` / `hid-over-i2c`.
5. Rollback if needed: `flashrom -p raiden_debug_spi:target=AP -w backups/stock.rom`.

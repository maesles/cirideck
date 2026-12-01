# Duet 11 (M889) — Full Linux, No Google (Tinker Route)

> ⚠️ **This is the risky path.** Read this whole file first. It wipes the device,
> is unsupported, and on this specific ARM board leaves you with **no touchscreen,
> no camera, no working speakers, and no tablet mode** as of November 2026.
> Keyboard, display, USB, and buttons work — which is why it's usable as a
> *keyboard-driven writing deck*, but little else.
>
> This file is deliberately separate from `writing-deck-setup.md`. That one is
> the safe, recommended route. This one removes Google and ChromeOS entirely.

---

## What you're actually getting (honest current state, Nov 2026)

| Component | Status |
|---|---|
| Display (internal panel) | ✅ works |
| Detachable folio keyboard + trackpad | ✅ works |
| USB ports / USB-C | ✅ works |
| Power & volume buttons | ✅ works |
| Touchscreen | ❌ broken |
| Tablet mode / rotation / sensors | ❌ broken |
| Camera | ❌ broken |
| Speakers / audio | ⚠️ not working; **risky** (wrong config can damage speakers) |
| GPU acceleration (Mali-G57) | ❌ none yet (CPU rendering only) |
| Suspend/resume & battery life | ⚠️ unverified, likely worse than ChromeOS |

**Consequence for a writing deck:** use the **folio keyboard + trackpad**, forget
the touchscreen and sound, and run a **lightweight** environment. On 4 GB, a
full GNOME/KDE desktop will feel heavy; prefer XFCE/LXQt or a bare window
manager, plus a light editor.

---

## Prerequisites

- **A second computer** (Linux/Windows/macOS) to download and flash an image.
- **A USB stick or microSD card, 8 GB+** (this is the boot medium).
- **A ChromeOS recovery USB** made *before* you start (safety net — lets you
  restore stock ChromeOS at any point). Use the "Chromebook Recovery Utility"
  browser extension.
- Back up anything on the device you care about — **Developer Mode wipes it.**

Good news on "bricking": this route does **not** flash firmware. You boot an OS
image from USB/SD via the stock bootloader, and optionally write it to the
internal eMMC. Both are reversible with the recovery USB. The real risks are
data loss, no touch/sound, and speaker damage if you experiment with audio.

---

## Step 1 — Enter Developer Mode (wipes the device)

1. Power the Duet 11 **off**.
2. Hold **Esc + Refresh (`↻`) + Power**. Release **Power** when the screen lights
   up; keep holding the other two until the recovery screen appears.
3. Press **Ctrl+D** to enable Developer Mode, then confirm (**Enter**).
4. The device reboots and transitions to Developer Mode (first time takes
   ~10–15 minutes and **erases all local data**).

After this, every boot shows an "OS verification is OFF" screen; press **Ctrl+D**
to continue into ChromeOS.

---

## Step 2 — Allow booting from external media (no Google login needed)

You do **not** need to sign in to do this.

1. Let ChromeOS boot to the **login screen**.
2. Press **Ctrl+Alt+F2** (the `→` / "forward" top-row key) to open the developer
   shell console.
3. Log in as **`chronos`** (no password in Developer Mode).
4. Run:
   ```sh
   sudo crossystem dev_boot_usb=1 dev_boot_altfw=1
   ```
5. Press **Ctrl+Alt+F1** (the `←` key) to return to the GUI.

This enables booting an external image. (Confirm the exact boot key for this
board against the project README — see Step 3.)

---

## Step 3 — Download and flash a Linux image

The images for this board are produced by the **hexdump0815** project and its
**velvet-os/imagebuilder** releases. The exact download link changes, so get the
**current** image from one of these (the status thread is the hub):

- Status / which image to use (board `ciri`, platform `geralt`):
  `https://github.com/hexdump0815/linux-mainline-on-arm-chromebooks/issues/39`
- Test images (releases):
  `https://github.com/velvet-os/imagebuilder`
- Mainline kernel progress + configs:
  `https://github.com/mkopec/ciri-mainline`

> The images are labelled by **platform** (`geralt`) — the Duet 11 is board
> `ciri`, a `geralt` variant, so a `geralt` image is what boots it. Confirm this
> in the thread; there are now several users running it successfully from USB.

**Flash the image** to the USB/SD from your second computer:

- **Linux:** `xzcat image.img.xz | sudo dd of=/dev/sdX bs=4M status=progress`
  (replace `/dev/sdX` with your stick — *triple-check*, don't nuke your own disk).
- **Windows:** Rufus (or balenaEtcher) → select the `.img`/`.img.xz`.
- **macOS:** balenaEtcher.

---

## Step 4 — Boot Linux from the USB

1. Power off, insert the USB/SD.
2. Power on to the "OS verification is OFF" screen.
3. Press the boot key for external media (**Ctrl+U** is the usual one on ARM
   boards — verify in the project README/thread).
4. You should land in a Linux environment running from the stick.

Everything at this stage runs from USB and **ChromeOS on the eMMC is untouched**
(you can always remove the stick and boot ChromeOS again). This is the safe way
to test whether the experience is acceptable to you before committing.

---

## Step 5 — (Optional) Install to internal eMMC (point of no return)

Once you're sure:

1. Follow the project's "install to internal storage" instructions for the
   `geralt`/`ciri` image. Usually this means writing the image to the internal
   eMMC device (`/dev/mmcblk0`) from within the booted Linux, or running a
   provided installer script.
2. **This erases ChromeOS permanently** and makes Linux the internal OS.

You can still go back afterward using the recovery USB (Step 6), but it means
reflashing stock ChromeOS — not a quick toggle.

---

## Step 6 — Recovery / going back to stock

- **Exit Developer Mode / restore ChromeOS:** boot the ChromeOS recovery USB
  (Esc + Refresh + Power), follow the prompts. This wipes everything and returns
  the device to a factory ChromeOS state.
- **If you only booted from USB and never touched eMMC:** just remove the stick
  and reboot — ChromeOS is still there.

---

## Writing-deck setup once you're in Linux

- Pick the **lightest** image/desktop the project offers (XFCE/LXQt or a WM).
- Editor options, in rough order of "feels fast on 4 GB + CPU rendering":
  1. **Terminal:** `wordgrinder` (console word processor) or `neovim`/`emacs`.
  2. **GUI, light:** `focuswriter` (fullscreen distraction-free), `ghostwriter`.
  3. **GUI, heavier:** Obsidian AppImage (`aarch64`) — works but will be
     CPU-rendered, so expect modest scrolling.
- **Back up your notes** (git to a private remote, or rclone) — on a tinker
  install, assume a wipe is always possible.
- **Do not experiment with audio** until the maintainers say it's safe; a wrong
  mixer value can blow the speakers.

---

## Sources

- Status thread (ciri/geralt): `https://github.com/hexdump0815/linux-mainline-on-arm-chromebooks/issues/39`
- Test images: `https://github.com/velvet-os/imagebuilder`
- Mainline tracking: `https://github.com/mkopec/ciri-mainline`
- postmarketOS ChromeOS install mechanics (dev mode + USB boot):
  `https://wiki.postmarketos.org/wiki/Category:ChromeOS`

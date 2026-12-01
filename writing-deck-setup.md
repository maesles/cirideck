# Lenovo Chromebook Duet 11 (M889) — Writing Deck Setup

## Device facts

| | |
|---|---|
| Model | Lenovo Chromebook Duet 11 (Gen 9), "11M889" |
| ChromeOS board name | `CIRI` (Google "Geralt" platform) |
| SoC | MediaTek Kompanio 838 (MT8188), **ARM64** (`aarch64`) |
| RAM / storage | 4 GB / 64 GB eMMC (both soldered) |
| GPU | Arm Mali-G57 MC3 |

**Why this matters:** because it is ARM (not Intel/AMD), MrChromebox firmware is
not available for it, so a full "replace ChromeOS with Linux" install is not a
supported path. Everything below uses ChromeOS's built-in **Linux development
environment (Crostini)** — a Debian container running inside ChromeOS. This is
the safe, reversible route and is more than enough for a writing device.

---

## Goal

A dedicated writing machine. Resume/unlock straight into:

- **Obsidian** — GUI markdown editor (vaults, links, plugins), or
- **WordGrinder** — a text-mode word processor in a fullscreen terminal.

Notes must be plain markdown/text and backed up off the device.

---

## Step 0 — enable Linux (keep the disk small)

1. Settings → **Developer** → **Linux development environment** → **Turn on**.
2. Set disk size to **10 GB** (plenty for Obsidian + WordGrinder + notes; leaves
   room on the 64 GB drive). Can be grown later.
3. When **Terminal** appears, open it and verify the architecture:

```bash
uname -m
```

Expected output: `aarch64`.

---

## Step 1 — Obsidian (GUI markdown)

Run in the Terminal:

```bash
# 1. Update and install Electron's dependencies
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y libfuse2 libnss3 libnspr4 libatk1.0-0 libatk-bridge2.0-0 \
  libcups2 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxrandr2 \
  libgbm1 libasound2 zlib1g nano

# 2. ARM64 quirk: Obsidian looks for libz.so, Debian ships libz.so.1
sudo ln -sf /usr/lib/aarch64-linux-gnu/libz.so.1 /usr/lib/aarch64-linux-gnu/libz.so
sudo ldconfig
```

2. In Chrome, go to **obsidian.md/download** → Linux → download the
   **AppImage (AArch64/ARM64)**. Do **not** download the `.deb` (amd64-only).
3. In the Files app, drag the downloaded `Obsidian-*.AppImage` from **Downloads**
   into **Linux files**.
4. Back in the Terminal:

```bash
mv ~/Obsidian-*.AppImage ~/obsidian.AppImage
chmod +x ~/obsidian.AppImage

# Test — Obsidian should open
./obsidian.AppImage --no-sandbox
```

If it opens, close it, then create a launcher icon so it appears in the app grid:

```bash
mkdir -p ~/.local/share/obsidian ~/.local/share/applications ~/.local/share/icons
mv ~/obsidian.AppImage ~/.local/share/obsidian/
cd ~/.local/share/obsidian
./obsidian.AppImage --appimage-extract >/dev/null 2>&1
ICON=$(find squashfs-root -iname '*obsidian*.png' | head -1)
cp "$ICON" ~/.local/share/icons/obsidian.png
rm -rf squashfs-root

cat > ~/.local/share/applications/obsidian.desktop <<EOF
[Desktop Entry]
Name=Obsidian
Comment=Writing
Exec=$HOME/.local/share/obsidian/obsidian.AppImage --no-sandbox
Icon=$HOME/.local/share/icons/obsidian.png
Terminal=false
Type=Application
Categories=Office;WordProcessor;
EOF
```

Obsidian now appears in the launcher under "Linux apps". If it doesn't show up
immediately, right-click the Terminal icon → **Shut down Linux**, then launch
Obsidian (this restarts the container).

**Writing-deck feel:** open/create the vault, then `Ctrl+P` → "Toggle focus
mode" to hide chrome, and press the fullscreen key (`⤢` / F4). On 4 GB, keep
Chrome tabs to a minimum while Obsidian is open.

---

## Step 2 — WordGrinder (text-mode word processor)

```bash
sudo apt install -y wordgrinder
```

Test with `wordgrinder`. It's a full-screen, distraction-free console word
processor. Controls:

- `Ctrl+H` — help
- `Ctrl+S` — save
- `Ctrl+Q` — quit
- `Ctrl+O` — open

Make **Terminal = instant writing** by appending this to the shell profile:

```bash
cat >> ~/.bashrc <<'EOF'

# Open straight into the word processor when the Terminal starts
if [ -z "$WG_RUN" ] && [ -t 0 ]; then
  export WG_RUN=1
  command -v wordgrinder >/dev/null 2>&1 && wordgrinder
fi
EOF
```

Now a new Terminal window drops straight into WordGrinder; `Ctrl+Q` returns to a
normal shell for maintenance. (Skip this block and just run `wordgrinder`
manually if you prefer a plain terminal.)

> Alternative: `sudo apt install neovim` plus the Goyo + Limelight plugins for a
> zen vim experience.

---

## Step 3 — make it feel like an appliance

- Right-click **Obsidian** and **Terminal** → **Pin to shelf**.
- In Obsidian, set it to reopen your vault on launch.
- **Don't power it off** — close the folio. It suspends, and opening it resumes
  instantly into whatever was fullscreen. That's the "boot straight into
  writing" behavior.

---

## Step 4 — back up your notes (important on 64 GB eMMC)

Notes live inside the Linux container. Back them up so a container wipe or
device loss doesn't take your writing with it.

- **Recommended (free, robust): git**
  ```bash
  sudo apt install -y git
  cd ~/Documents
  git init notes
  git -C notes add -A && git -C notes commit -m "checkpoint"
  # then push to a PRIVATE remote (GitHub/Gitea/etc.)
  ```
- **Easiest (paid):** Obsidian Sync.
- **Drive sync:** `sudo apt install -y rclone`, run `rclone config` to Google
  Drive, sync the vault folder on a schedule.

---

## Daily flow

1. Open the folio → instant resume (or PIN unlock).
2. Tap **Obsidian** (GUI) or **Terminal** (drops into WordGrinder).
3. Fullscreen + focus mode = distraction-free page.
4. Commit/sync at the end of a session.

---

## Notes / troubleshooting

- **4 GB reality:** use WordGrinder as the daily driver and Obsidian for
  vault/link work; avoid running both with many Chrome tabs.
- **Rendering:** the Linux container uses CPU rendering on this ARM chip (GPU
  disabled by default in ChromeOS 131+). Fine for text; don't expect smooth
  scrolling with heavy themes/plugins.
- **Grow the Linux disk later:** Settings → Developer → Linux development
  environment → Disk size.
- **Full Linux (replace ChromeOS, no Google):** possible but rough — see
  `full-linux-tinker.md` for the Developer Mode + USB-boot route and its
  trade-offs (no touchscreen/sound/tablet mode). This setup is the safe,
  recommended path for a writing deck.

# writerdeck

A distraction-free writing deck on the Lenovo Chromebook Duet 11 (ciri, MT8188):
coreboot → LinuxBoot (u-root) → kexec → Debian trixie, booting straight into
WordGrinder under the cage kiosk.

Everything on the device ships as `.deb`s from a signed apt repo hosted in a
GitHub repo (served by GitHub Pages). The USB image is built *from* that repo, so
after install the device updates with plain `apt update && apt upgrade`.

| package | what |
|---|---|
| `writerdeck` | kiosk (`writerdeck-kiosk.service` on tty1), boot splash, getty/ssh escape hatches, u-root kernel hook, `writerdeck-install-emmc` |
| `writerdeck-archive-keyring` | repo signing key + `/etc/apt/sources.list.d/writerdeck.sources` |
| `linux-image-ciri` | metapackage → newest `linux-image-<kver>` (mkopec/linux `ciri-full`) |
| `ciri-support` | mkopec/ciri-mainline, republished |

Sources: `packaging/<pkg>/root/` (files) + `packaging/<pkg>/DEBIAN/` (control
template, maintainer scripts). Config: `scripts/config.sh`, overridden by a
gitignored `config.local.sh`.

## One-time setup

1. The apt repo lives on an orphan `gh-pages` branch of this repo's GitHub
   remote (checked out at `apt-repo/`). After the first `make publish` creates
   it, set Settings → Pages → "Deploy from a branch" → `gh-pages`, `/ (root)`.
2. `config.local.sh`:
   ```sh
   APT_URL=https://<you>.github.io/<repo>
   APT_GIT_REMOTE=git@github.com:<you>/<repo>.git
   # APT_GIT_BRANCH=gh-pages   (default)
   ```
3. Build container: `scripts/docker.sh` (or `make docker`) builds
   `docker/Dockerfile` (Debian trixie + every build dependency) and opens a
   shell in it with the repo at `/work`. Pass a command to run it instead, e.g.
   `scripts/docker.sh make packages-nok`. It uses docker, or podman when docker
   isn't installed; rootless podman can't run `make image`/`make flash`, so use
   `CONTAINER_ENGINE="sudo podman" scripts/docker.sh` for those. In your own
   Debian box: `make deps`.
4. `make keygen` — creates the signing key and writes its public half to
   `packaging/writerdeck-archive-keyring/root/usr/share/keyrings/`. Commit that
   file, and back up the secret key (the command prints how).

## Releasing updates

```sh
make release          # build all .debs (kernel too) + publish to GitHub
make packages-nok publish   # kiosk/ciri-support only, no kernel rebuild
```

`make repo` does the import without pushing. The repo keeps the newest
`KEEP_KERNELS` (2) kernels, and refuses any .deb over GitHub's 100 MB file
limit (modules are stripped to stay under it).

Versions need no manual bumps: writerdeck packages are `0~<UTC stamp>+g<sha>`,
kernels `<kver>-<UTC stamp>`, ciri-support `0~git<commit date>.<sha>`.

## Fresh install

```sh
make packages repo    # or reuse an existing apt-repo/ checkout
make image            # sudo; WITH_OBSIDIAN=1 to bundle the Obsidian AppImage
make flash            # sudo; writes ciri-debian.img to a USB stick
```

On the Duet: boot the stick (Ctrl+U), log in as writer/writer (tty1 autologs
in as `writer`; root's password is locked, use `sudo`), run
`sudo writerdeck-install-emmc` (`--yes` to skip the prompt), then flash coreboot
(see `first-flash.md`). Change the writer password.

## Moving an existing device onto apt

```sh
curl -fsSL $APT_URL/writerdeck.gpg -o /usr/share/keyrings/writerdeck-archive-keyring.gpg
cat > /etc/apt/sources.list.d/writerdeck.sources <<EOF
Types: deb
URIs: $APT_URL
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/writerdeck-archive-keyring.gpg
EOF
apt update && apt install writerdeck
rm -f /usr/local/bin/writerdeck /usr/local/bin/writerdeck-shell
# then delete the writerdeck block appended to /root/.profile
# (the kiosk now runs as writerdeck-kiosk.service)
```

The kiosk is `writerdeck-kiosk.service` (cage on tty1, as `writer`), started
early in boot with seat access from `seatd` rather than a logind session;
`writer` manages networking through a polkit rule for the `netdev` group. To get a
shell on tty1 instead: `sudo systemctl stop writerdeck-kiosk && sudo systemctl
start getty@tty1` (`disable` it to keep it off across boots). tty2–6, the
serial console and SSH always have a getty/login.

The lock button and the keyboard cover lock the deck (`writerdeck-lockd`):
screen off and keyboard/touch ignored; the button again or opening the cover
unlocks. After `WRITERDECK_LOCK_SUSPEND` seconds locked (default 300, `0` =
never, in `/etc/default/writerdeck`) it suspends to RAM; the button or opening
the cover wakes it. Holding the button powers off cleanly.

The first `apt install` pulls the packaged kernel and rewrites
`/boot/grub/grub.cfg` for it. The old `/boot/Image-<kver>` kernel stays on disk
as a fallback until you delete it.

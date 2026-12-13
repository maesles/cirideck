#!/usr/bin/env bash
# Build every .deb that goes into the writerdeck apt repo, into $OUT:
#
#   linux-image-<kver>, linux-headers-<kver>, linux-image-ciri   (build-kernel-deb.sh)
#   ciri-support                    (mkopec/ciri-mainline, republished as-is)
#   writerdeck, writerdeck-archive-keyring                       (packaging/)
#
# Usage: build-packages.sh [--no-kernel]
#   --no-kernel  skip the (slow) kernel build, e.g. for a kiosk-only update
set -euo pipefail

. "$(dirname "$0")/config.sh"
. "$ROOT/scripts/lib.sh"

BUILD_KERNEL=1
for a in "$@"; do
  case "$a" in
    --no-kernel) BUILD_KERNEL=0 ;;
    *) echo "error: unknown argument $a" >&2; exit 1 ;;
  esac
done

require_apt_url
command -v dpkg-deb >/dev/null 2>&1 || { echo "error: dpkg-deb not found" >&2; exit 1; }
[ -s "$KEYRING_FILE" ] || { echo "error: $KEYRING_FILE missing — run 'make keygen' first" >&2; exit 1; }

# start clean: $OUT holds exactly this build, which publish-repo.sh imports
mkdir -p "$OUT"
rm -f "$OUT"/*.deb

# Version for our own packages: monotonic stamp + the commit it came from.
SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo nogit)"
git -C "$ROOT" diff --quiet HEAD -- packaging 2>/dev/null || SHA="${SHA}.dirty"
WD_VERSION="0~${BUILD_STAMP}+g${SHA}"

if [ "$BUILD_KERNEL" -eq 1 ]; then
  echo "=== kernel ==="
  "$ROOT/scripts/build-kernel-deb.sh"
fi

echo "=== ciri-support ==="
SRC_DIR="${SRC_DIR:-$ROOT/ciri-mainline}"
if [ ! -d "$SRC_DIR/.git" ]; then
  git clone https://github.com/mkopec/ciri-mainline.git "$SRC_DIR"
fi
# upstream has no tags, so `git describe` is a bare hash; derive a sortable
# version from the commit date instead.
CS_VERSION="0~git$(TZ=UTC git -C "$SRC_DIR" log -1 --date=format-local:%Y%m%d%H%M%S --format=%cd).$(git -C "$SRC_DIR" rev-parse --short HEAD)"
( cd "$SRC_DIR" && ./package/build.sh "$CS_VERSION" "$OUT" )

echo "=== writerdeck-archive-keyring ==="
KR_STAGE="$(mktemp -d)"
trap 'rm -rf "$KR_STAGE"' EXIT
cp -a "$ROOT/packaging/writerdeck-archive-keyring/." "$KR_STAGE/"
mkdir -p "$KR_STAGE/root/etc/apt/sources.list.d"
cat > "$KR_STAGE/root/etc/apt/sources.list.d/writerdeck.sources" <<EOF
Types: deb
URIs: $APT_URL
Suites: $SUITE
Components: $COMPONENT
Signed-By: /usr/share/keyrings/writerdeck-archive-keyring.gpg
EOF
build_deb "$KR_STAGE" "$WD_VERSION" "$OUT"

echo "=== writerdeck ==="
build_deb "$ROOT/packaging/writerdeck" "$WD_VERSION" "$OUT"

echo
echo "packages in $OUT:"
ls -la "$OUT"

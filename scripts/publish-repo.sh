#!/usr/bin/env bash
# Import the .debs from $OUT into the signed apt repo at $APT_REPO_DIR
# (a reprepro tree inside a clone of the GitHub repo served by GitHub Pages).
#
# Usage:
#   publish-repo.sh           # update the local repo only (image builds use it)
#   publish-repo.sh --push    # ...then commit + push it to GitHub
#
# Requires: reprepro, gnupg (with $GPG_KEY's secret key), git.
set -euo pipefail

. "$(dirname "$0")/config.sh"

PUSH=0
for a in "$@"; do
  case "$a" in
    --push) PUSH=1 ;;
    *) echo "error: unknown argument $a" >&2; exit 1 ;;
  esac
done

require_apt_url
for t in reprepro gpg git dpkg-deb; do
  command -v "$t" >/dev/null 2>&1 || { echo "error: $t not found — apt install reprepro gnupg git" >&2; exit 1; }
done

# The key we sign with must be the one the devices trust.
SIGN_FPR="$(gpg --batch --with-colons --list-secret-keys "$GPG_KEY" 2>/dev/null | awk -F: '/^fpr:/{print $10; exit}')"
[ -n "$SIGN_FPR" ] || { echo "error: no secret key '$GPG_KEY' in gpg — run 'make keygen' or set GPG_KEY" >&2; exit 1; }
SHIP_FPR="$(gpg --batch --with-colons --show-keys "$KEYRING_FILE" 2>/dev/null | awk -F: '/^fpr:/{print $10; exit}')"
if [ "$SIGN_FPR" != "$SHIP_FPR" ]; then
  echo "error: signing key $SIGN_FPR != shipped keyring $SHIP_FPR ($KEYRING_FILE)" >&2
  exit 1
fi

shopt -s nullglob
DEBS=("$OUT"/*.deb)
shopt -u nullglob
[ "${#DEBS[@]}" -gt 0 ] || { echo "error: no .debs in $OUT — run build-packages.sh first" >&2; exit 1; }
for d in "${DEBS[@]}"; do
  sz="$(stat -c%s "$d")"
  if [ "$sz" -gt "$MAX_DEB_BYTES" ]; then
    echo "error: $(basename "$d") is $((sz / 1048576)) MB — over GitHub's per-file limit" >&2
    exit 1
  fi
done

# ---- repo checkout: $APT_GIT_BRANCH of $APT_GIT_REMOTE ----
if [ ! -d "$APT_REPO_DIR/.git" ]; then
  mkdir -p "$APT_REPO_DIR"
  git -C "$APT_REPO_DIR" init -q -b "$APT_GIT_BRANCH"
  if [ -n "${APT_GIT_REMOTE:-}" ]; then
    git -C "$APT_REPO_DIR" remote add origin "$APT_GIT_REMOTE"
    if git -C "$APT_REPO_DIR" ls-remote --exit-code --heads origin "$APT_GIT_BRANCH" >/dev/null 2>&1; then
      echo ">> fetching existing $APT_GIT_BRANCH from $APT_GIT_REMOTE"
      git -C "$APT_REPO_DIR" fetch -q origin "$APT_GIT_BRANCH"
      git -C "$APT_REPO_DIR" checkout -q -B "$APT_GIT_BRANCH" FETCH_HEAD
      git -C "$APT_REPO_DIR" branch -q -u "origin/$APT_GIT_BRANCH" 2>/dev/null || true
    else
      echo ">> $APT_GIT_BRANCH doesn't exist on $APT_GIT_REMOTE yet; starting it fresh (orphan)"
    fi
  fi
fi
CUR_BRANCH="$(git -C "$APT_REPO_DIR" symbolic-ref --short HEAD 2>/dev/null || true)"
if [ "$CUR_BRANCH" != "$APT_GIT_BRANCH" ]; then
  echo "error: $APT_REPO_DIR is on branch '$CUR_BRANCH', expected '$APT_GIT_BRANCH'" >&2
  exit 1
fi

mkdir -p "$APT_REPO_DIR/conf"
cat > "$APT_REPO_DIR/conf/distributions" <<EOF
Origin: writerdeck
Label: writerdeck
Codename: $SUITE
Suite: $SUITE
Architectures: arm64
Components: $COMPONENT
Description: writerdeck packages for the Lenovo Duet 11 (ciri)
SignWith: $SIGN_FPR
EOF

REPREPRO=(reprepro -b "$APT_REPO_DIR")

echo ">> importing ${#DEBS[@]} packages into $SUITE/$COMPONENT"
for d in "${DEBS[@]}"; do
  name="$(dpkg-deb -f "$d" Package)"; ver="$(dpkg-deb -f "$d" Version)"
  # an unchanged rebuild (e.g. same ciri-support commit) keeps its version but
  # not its checksum; reprepro would reject it, so keep the published copy
  if [ -n "$("${REPREPRO[@]}" listfilter "$SUITE" "Package (== $name), Version (== $ver)" 2>/dev/null)" ]; then
    echo ">> $name $ver already published, skipping"
    continue
  fi
  "${REPREPRO[@]}" -C "$COMPONENT" includedeb "$SUITE" "$d"
done

# ---- keep only the newest $KEEP_KERNELS kernel versions ----
# never prune the kernel linux-image-ciri currently depends on
CURRENT_KERNEL="$("${REPREPRO[@]}" --list-format '${Depends}\n' list "$SUITE" linux-image-ciri 2>/dev/null \
  | sed -n 's/^\(linux-image-[^ ]*\).*/\1/p' | head -1 || true)"
CURRENT_KVER="${CURRENT_KERNEL#linux-image-}"
prune() {   # prune <package-name-regex>
  "${REPREPRO[@]}" --list-format '${package} ${version}\n' listmatched "$SUITE" "$1" \
    | sort -u | sort -k2,2V \
    | head -n "-$KEEP_KERNELS" | awk '{print $1}' \
    | awk -v k="-$CURRENT_KVER" 'k == "-" || substr($0, length($0) - length(k) + 1) != k' \
    | while read -r pkg; do
        echo ">> pruning $pkg"
        "${REPREPRO[@]}" remove "$SUITE" "$pkg"
      done
}
prune 'linux-image-[0-9]*'
prune 'linux-headers-[0-9]*'
"${REPREPRO[@]}" deleteunreferenced
"${REPREPRO[@]}" export "$SUITE"

# ---- public key + landing page ----
gpg --batch --export "$SIGN_FPR" > "$APT_REPO_DIR/writerdeck.gpg"
touch "$APT_REPO_DIR/.nojekyll"
cat > "$APT_REPO_DIR/index.html" <<EOF
<!doctype html>
<meta charset="utf-8">
<title>writerdeck apt repository</title>
<h1>writerdeck apt repository</h1>
<p>Packages for the writerdeck distro on the Lenovo Duet 11 (ciri, MT8188), Debian $SUITE arm64.</p>
<p>Signing key fingerprint: <code>$SIGN_FPR</code></p>
<pre>
curl -fsSL $APT_URL/writerdeck.gpg -o /usr/share/keyrings/writerdeck-archive-keyring.gpg
cat > /etc/apt/sources.list.d/writerdeck.sources &lt;&lt;'EOF2'
Types: deb
URIs: $APT_URL
Suites: $SUITE
Components: $COMPONENT
Signed-By: /usr/share/keyrings/writerdeck-archive-keyring.gpg
EOF2
apt update &amp;&amp; apt install writerdeck
</pre>
EOF

"${REPREPRO[@]}" check "$SUITE"
"${REPREPRO[@]}" checkpool fast

echo
"${REPREPRO[@]}" list "$SUITE"

if [ "$PUSH" -eq 1 ]; then
  echo ">> pushing to GitHub"
  git -C "$APT_REPO_DIR" add -A
  if git -C "$APT_REPO_DIR" diff --cached --quiet; then
    echo ">> nothing changed"
  else
    git -C "$APT_REPO_DIR" commit -q -m "publish $BUILD_STAMP"
    git -C "$APT_REPO_DIR" push -u origin "$APT_GIT_BRANCH"
  fi
  echo ">> live at $APT_URL (once Pages finishes deploying)"
else
  echo ">> local repo updated at $APT_REPO_DIR (not pushed; use --push)"
fi

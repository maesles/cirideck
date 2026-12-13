#!/usr/bin/env bash
# Shared configuration for the writerdeck package / repo / image scripts.
# Sourced, not executed. Every value can be overridden from the environment or
# from a gitignored config.local.sh at the repo root.

ROOT="${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
[ -f "$ROOT/config.local.sh" ] && . "$ROOT/config.local.sh"

# Public URL of the apt repo (the GitHub Pages site of the apt repo's GitHub repo).
APT_URL="${APT_URL:-https://CHANGEME.github.io/writerdeck-apt}"
# Branch of APT_GIT_REMOTE that holds the repo (Pages serves it). Kept as an
# orphan branch, so it shares no history with the source.
APT_GIT_BRANCH="${APT_GIT_BRANCH:-gh-pages}"
# Local checkout of that branch; publish-repo.sh writes the reprepro tree here.
APT_REPO_DIR="${APT_REPO_DIR:-$ROOT/apt-repo}"
# GPG key (fingerprint or uid) that signs the repo. `make keygen` creates one.
GPG_KEY="${GPG_KEY:-writerdeck-archive}"
# Maintainer field for the packages built here.
MAINTAINER="${MAINTAINER:-writerdeck <writerdeck@localhost>}"
# Debian suite the packages target (also the rootfs release).
SUITE="${SUITE:-trixie}"
COMPONENT="${COMPONENT:-main}"
# How many linux-image-<kver> versions to keep in the repo.
KEEP_KERNELS="${KEEP_KERNELS:-2}"
# Where build-packages.sh drops .debs.
OUT="${OUT:-$ROOT/out/debs}"
# GitHub rejects files > 100 MB; stay under it with some margin.
MAX_DEB_BYTES="${MAX_DEB_BYTES:-$((95 * 1024 * 1024))}"

# Public half of the signing key, committed, shipped by writerdeck-archive-keyring.
KEYRING_FILE="$ROOT/packaging/writerdeck-archive-keyring/root/usr/share/keyrings/writerdeck-archive-keyring.gpg"

# Monotonic build stamp, shared by everything built in one run.
BUILD_STAMP="${BUILD_STAMP:-$(date -u +%Y%m%d%H%M)}"
export BUILD_STAMP

require_apt_url() {
  case "$APT_URL" in
    *CHANGEME*)
      echo "error: APT_URL is not set — put APT_URL=https://<you>.github.io/<repo> in config.local.sh" >&2
      exit 1 ;;
  esac
}

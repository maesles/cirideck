#!/usr/bin/env bash
# One-time: create the apt repo signing key (no passphrase, so publishing is
# non-interactive — keep ~/.gnupg private and back the key up) and export its
# public half into the writerdeck-archive-keyring package.
set -euo pipefail
. "$(dirname "$0")/config.sh"

if gpg --batch --list-secret-keys "$GPG_KEY" >/dev/null 2>&1; then
  echo ">> secret key '$GPG_KEY' already exists, not generating"
else
  echo ">> generating ed25519 signing key '$GPG_KEY'"
  gpg --batch --passphrase '' --quick-gen-key "$GPG_KEY" ed25519 sign never
fi

mkdir -p "$(dirname "$KEYRING_FILE")"
gpg --batch --export "$GPG_KEY" > "$KEYRING_FILE"
FPR="$(gpg --batch --with-colons --show-keys "$KEYRING_FILE" | awk -F: '/^fpr:/{print $10; exit}')"
echo ">> exported $FPR -> ${KEYRING_FILE#$ROOT/}"
echo ">> commit that file. Back up the secret key with:"
echo "     gpg --export-secret-keys --armor $FPR > writerdeck-archive.secret.asc"

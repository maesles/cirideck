#!/usr/bin/env bash
set -euo pipefail

# Convenience wrapper: the full pipeline + image assembly lives in
# assemble-image.sh. This just delegates so `./scripts/build-image.sh` keeps
# working with the same name.

exec "$(dirname "$0")/assemble-image.sh" "$@"

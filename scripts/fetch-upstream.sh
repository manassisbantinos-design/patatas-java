#!/usr/bin/env bash
# Fetch pinned upstream build scripts. Does NOT run them.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source config/versions.env
if [ -d upstream-build/.git ]; then
  echo "upstream-build exists; remove it manually to refetch pinned commit."
  exit 0
fi
git clone --depth 1 --branch "$UPSTREAM_BRANCH" "$UPSTREAM_REPO" upstream-build
echo "Fetched $UPSTREAM_BRANCH (expected $UPSTREAM_COMMIT)"
echo "Verify commit, read upstream README/CI, pin NDK before building."

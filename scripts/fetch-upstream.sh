#!/usr/bin/env bash
# Fetch pinned upstream build scripts. Does NOT run them.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source config/versions.env
verify_pin() {
  local head
  head="$(git -C upstream-build rev-parse HEAD)"
  if [ "$head" != "$UPSTREAM_COMMIT" ]; then
    echo "FAIL upstream-build HEAD $head != pinned $UPSTREAM_COMMIT" >&2
    echo "Remove upstream-build manually and refetch; do not build." >&2
    exit 1
  fi
  echo "OK upstream-build at pinned commit $head"
}
if [ -d upstream-build/.git ]; then
  echo "upstream-build exists; remove it manually to refetch pinned commit."
  verify_pin
  exit 0
fi
git clone --depth 1 --branch "$UPSTREAM_BRANCH" "$UPSTREAM_REPO" upstream-build
verify_pin
echo "Fetched $UPSTREAM_BRANCH at pinned $UPSTREAM_COMMIT"
echo "Read upstream README/CI, pin NDK before building."

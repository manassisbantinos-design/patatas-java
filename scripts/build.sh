#!/usr/bin/env bash
# Patatas Java prototype build entry point.
# First milestone: reproduce upstream Android ARM64 JRE 21/25 unmodified,
# then apply patches/ and strip server-only runtime.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source config/versions.env
# shellcheck disable=SC1091
source config/arm-flags.env
# Fail closed before any build step if baseline flags ever grow
# past the Kirin-710-safe allowlist (docs/LSE-ARMV82-AUDIT.md).
./scripts/arm-flags.sh --check >/dev/null
JAVA_VERSION=25
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    *)
      case " $JAVA_VERSIONS " in
        *" $arg "*) JAVA_VERSION="$arg" ;;
        *) echo "usage: build.sh [${JAVA_VERSIONS// /|}] [--dry-run]" >&2; exit 2 ;;
      esac
      ;;
  esac
done
if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY RUN Patatas Java $JAVA_VERSION target=$TARGET vendor=$VENDOR"
  echo "1 fetch upstream $UPSTREAM_BRANCH@$UPSTREAM_COMMIT"
  echo "2 verify NDK ($NDK_VERSION) + boot JDK $JAVA_VERSION on x86_64 host"
  echo "3 apply patches/*.patch in order"
  echo "4 upstream configure/make images (headless, server VM)"
  echo "  baseline CFLAGS: $PATATAS_ARM_BASELINE_CFLAGS (outline-atomics, Kirin710-safe; CI injects via scripts/arm-flags.sh --inject)"
  echo "5 strip runtime (scripts/strip-runtime.sh), package tar.xz + sha256"
  exit 0
fi
command -v git >/dev/null || { echo "git missing"; exit 1; }
[ -d upstream-build ] || { echo "Run scripts/fetch-upstream.sh first"; exit 1; }
if [ "$NDK_VERSION" = "self-downloaded-by-pinned-recipe-print-in-ci" ]; then
  echo "BLOCKED locally: recipe self-downloads boot JDK 24.0.2 + NDK in CI."
  echo "Use .github/workflows/build.yml (dispatch, artifact only) or a normal"
  echo "x86_64 machine: see docs/BUILDING.md exact commands."
  exit 2
fi
echo "TODO prototype: wire upstream build steps after NDK pin + phone harness."
exit 2

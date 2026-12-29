#!/usr/bin/env bash
# Patatas Java ARM baseline flags: single source of truth is
# config/arm-flags.env. Audit: docs/LSE-ARMV82-AUDIT.md.
#
# Usage:
#   arm-flags.sh            print baseline CFLAGS (one line)
#   arm-flags.sh --check    validate config; fail on anything
#                           beyond the Kirin-710-safe baseline
#   arm-flags.sh --inject <recipe-dir>
#                           wire the flags into every recipe
#                           script that passes --with-extra-cflags
#                           to OpenJDK configure, by exporting
#                           CFLAGS at the top of that script (the
#                           recipe appends to CFLAGS and forwards
#                           it via --with-extra-cflags/cxxflags).
#                           Idempotent; fails loud if no such
#                           script is found, if a dangerous
#                           -march/+lse/UseLSE is already present
#                           in a non-comment line, or if the
#                           injection cannot be verified by grep.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source config/arm-flags.env

check() {
  # Strict allowlist: exactly the one proven-safe flag. Any march
  # bump, +lse/+crypto, -mcpu, or forced UseLSE in the baseline
  # config is a SIGILL risk on ARMv8.0 (Kirin 710) and fails here
  # instead of on a phone. Widening this list needs the device
  # cpuinfo capture + benchmark gate in docs/LSE-ARMV82-AUDIT.md.
  if [ "$PATATAS_ARM_BASELINE_CFLAGS" != "-moutline-atomics" ]; then
    echo "FAIL baseline CFLAGS must be exactly '-moutline-atomics'," >&2
    echo "got: $PATATAS_ARM_BASELINE_CFLAGS" >&2
    return 1
  fi
  echo "OK baseline CFLAGS: $PATATAS_ARM_BASELINE_CFLAGS"
}

inject() {
  local dir="${1:?usage: arm-flags.sh --inject <recipe-dir>}"
  check >/dev/null
  local flag="$PATATAS_ARM_BASELINE_CFLAGS"
  local files
  files="$(grep -rl --include='*.sh' -- '--with-extra-cflags' "$dir" || true)"
  if [ -z "$files" ]; then
    echo "FAIL no script with --with-extra-cflags under $dir;" >&2
    echo "outline-atomics NOT wired, refusing to pretend." >&2
    return 1
  fi
  local f
  for f in $files; do
    if grep -v '^[[:space:]]*#' "$f" \
        | grep -qE -- '-march=armv8\.[1-9]|\+lse|UseLSE|-mcpu='; then
      echo "FAIL $f already carries armv8.1+/+lse/UseLSE/-mcpu;" >&2
      echo "that SIGILLs on Kirin 710 (ARMv8.0). Not building." >&2
      return 1
    fi
    if grep -qF -- "$flag" "$f"; then
      echo "OK already wired: $f"
      continue
    fi
    # Insert right after the shebang (or at line 1 if none), so
    # the recipe's later CFLAGS+= appends keep the flag and
    # configure receives it via --with-extra-cflags/cxxflags.
    local tmp
    tmp="$(mktemp)"
    awk -v line="export CFLAGS=\"\${CFLAGS:-} $flag\" # Patatas: outline-atomics, Kirin710-safe (docs/LSE-ARMV82-AUDIT.md)" '
      NR==1 && /^#!/ { print; print line; next }
      NR==1 { print line }
      { print }
    ' "$f" > "$tmp"
    cat "$tmp" > "$f"
    rm -f "$tmp"
    grep -qF -- "$flag" "$f" || {
      echo "FAIL injection not verifiable in $f" >&2; return 1; }
    echo "OK wired $flag into $f"
  done
}

case "${1:-}" in
  "") check >/dev/null && echo "$PATATAS_ARM_BASELINE_CFLAGS" ;;
  --check) check ;;
  --inject) inject "${2:-}" ;;
  *) echo "usage: arm-flags.sh [--check|--inject <recipe-dir>]" >&2; exit 2 ;;
esac

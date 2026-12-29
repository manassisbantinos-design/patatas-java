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
#                           -march bump/native, +lse/+crypto/
#                           +sve-class extension, UseLSE/UseSVE
#                           or -mcpu is already present in a
#                           non-comment line of ANY recipe
#                           script, in an added line of any
#                           *.diff/*.patch, or in a non-comment
#                           line of any Makefile*/*.mk/*.m4
#                           under the recipe dir (pre-scan:
#                           nothing is wired before every file
#                           passes), or if
#                           the injection cannot be verified
#                           by grep.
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

# Scan-copy normalization (never touches the real file): join
# backslash line-continuations and drop quote characters, so
# split spellings like -march=armv\<newline>8.2-a or the
# quote-concatenation '-march=armv'8.2-a read as the flag they
# build at runtime instead of slipping past the regex.
normalize_scan() {
  sed -e ':a' -e '/\\$/N' -e 's/\\\n//' -e 'ta' | tr -d "'\""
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
  # Dangerous = anything beyond the ARMv8.0 floor the baseline
  # promises (docs/ARM-FLAGS.md): -march armv8.1+/armv9/native,
  # optional-extension +flags (+crypto is optional on ARMv8.0
  # cores; +sve/+fp16/+dotprod/+rcpc/+jscvt/+pauth/+mte/+bf16/
  # +i8mm are v8.1+/v8.2+), forced HotSpot UseLSE/UseSVE, -mcpu.
  # Deliberately NOT rejected: -march=armv8-a (the floor itself),
  # +crc (still gated on a real cpuinfo capture before WE add
  # it; a recipe already carrying it is a separate audit), and
  # -mtune (scheduling only, emits no new ISA).
  # Variable expansion in flag context is unresolvable by text
  # scan (ARCH=8.2; -march=armv$ARCH-a, +$EXT): fail closed on
  # -march/-mcpu/extension carrying a $ or make $(...) instead
  # of calling it safe. Plain -march=armv8-a stays allowed.
  local dangerous='-march=(armv(8\.[1-9]|9)|native)|\+(lse|crypto|sve[0-9]*|fp16|dotprod|rcpc|jscvt|pauth|mte|bf16|i8mm)|Use(LSE|SVE)|-mcpu=|-(march|mcpu)=[^[:space:]"'"'"']*\$|\+(\$|\$\()'
  local f all_sh
  # Pre-scan EVERY *.sh under the recipe dir, not only the
  # configure-bearing scripts wired below: a helper/global
  # script can export CFLAGS="-march=armv8.2-a" and the
  # configure script then forwards it via --with-extra-cflags,
  # so scanning only the latter misses exactly that shape
  # (header promise: ANY recipe script). Wiring still targets
  # only $files. Scan before wiring any: a dangerous flag in
  # the last script must not leave earlier scripts half-wired.
  all_sh="$(find "$dir" -type f -name '*.sh' | sort)"
  for f in $all_sh; do
    if grep -v '^[[:space:]]*#' "$f" | normalize_scan \
        | grep -qE -- "$dangerous"; then
      echo "FAIL $f already carries a beyond-ARMv8.0 flag" >&2
      echo "(-march bump/native, +lse/+crypto/+sve-class," >&2
      echo "UseLSE/UseSVE or -mcpu); that SIGILLs on Kirin 710" >&2
      echo "(ARMv8.0). Nothing wired. Not building." >&2
      return 1
    fi
  done
  # Same pre-scan for recipe patches: a *.diff/*.patch applied
  # to the OpenJDK tree can add -march=armv8.2-a+lse to a
  # makefile/.m4 exactly as surely as a script exporting it,
  # and the *.sh scan above never sees it. Only ADDED lines
  # count (leading '+', not the '+++' header): removed/context
  # lines are what the patch takes away or leaves, so a patch
  # REMOVING a dangerous flag must not be blocked. Comment
  # lines are dropped after stripping the '+', same as *.sh.
  local patch_files
  patch_files="$(find "$dir" -type f \
    \( -name '*.diff' -o -name '*.patch' \) | sort)"
  for f in $patch_files; do
    if grep -E '^\+' "$f" | grep -vE '^\+\+\+' | sed 's/^+//' \
        | grep -v '^[[:space:]]*#' | normalize_scan \
        | grep -qE -- "$dangerous"; then
      echo "FAIL $f adds a beyond-ARMv8.0 flag in a patch line" >&2
      echo "(-march bump/native, +lse/+crypto/+sve-class," >&2
      echo "UseLSE/UseSVE or -mcpu); that SIGILLs on Kirin 710" >&2
      echo "(ARMv8.0). Nothing wired. Not building." >&2
      return 1
    fi
  done
  # Same pre-scan for build files shipped directly in the
  # recipe dir: a Makefile/*.mk/*.m4 can set CFLAGS (or an m4
  # macro expanding into configure flags) with a dangerous
  # flag without any script or patch mentioning it. Comments:
  # make/m4 '#' (full-line or trailing) and m4 'dnl' to end of
  # line are stripped first, so documenting the ban does not
  # block; anything before the comment still counts.
  local make_files
  make_files="$(find "$dir" -type f \
    \( -name 'Makefile*' -o -name 'makefile*' \
       -o -name 'GNUmakefile*' -o -name '*.mk' \
       -o -name '*.gmk' -o -name '*.m4' \) | sort)"
  for f in $make_files; do
    if sed -e 's/[[:space:]]#.*$//' \
           -e 's/^[[:space:]]*#.*$//' \
           -e 's/\(^\|[[:space:]]\)dnl\([[:space:]]\|$\).*/\1/' \
           "$f" | normalize_scan \
        | grep -qE -- "$dangerous"; then
      echo "FAIL $f already carries a beyond-ARMv8.0 flag" >&2
      echo "(-march bump/native, +lse/+crypto/+sve-class," >&2
      echo "UseLSE/UseSVE or -mcpu); that SIGILLs on Kirin 710" >&2
      echo "(ARMv8.0). Nothing wired. Not building." >&2
      return 1
    fi
  done
  for f in $files; do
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

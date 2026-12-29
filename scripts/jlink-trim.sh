#!/usr/bin/env bash
# Patatas jlink module-trim gate (patch 0006). Docs: docs/JLINK-TRIM.md.
#
# Honest status: builds NOTHING. No trimmed image exists; the
# recipe still builds the stock full image. This is the
# fail-loud gate a future trimmed image must pass, because a
# missing module only surfaces when a plugin loads that class
# on a child's phone.
#
# Usage:
#   jlink-trim.sh --check
#       Validate config/jlink-trim.env. Off = pass. On without
#       baseline pin + smoke attestation, with a forbidden or
#       duplicate module, or missing a required module = fail.
#   jlink-trim.sh --plan
#       Print the recipe-side jlink plan. Builds/downloads nothing.
#   jlink-trim.sh --modules
#       Module list for the recipe to consume, ONLY when on.
#       Off prints nothing on stdout (recipe stays stock).
#   jlink-trim.sh --verify-dir <jre-dir> [--require]
#       Parse MODULES="..." from <jre-dir>/release (no execution
#       of the aarch64 binary needed). Malformed/duplicate
#       module names fail always. When on or --require: every
#       required module present, no forbidden module present.
#       When off without --require: a stock image passes and
#       forbidden modules are reported as trim candidates
#       (BASELINE), never claimed as trimmed. Missing
#       release/MODULES fails when on/--require, and is
#       reported UNVERIFIABLE (pass) only when off.
#
# Test hook: PATATAS_JLINK_ENV_FILE overrides the config path.
set -euo pipefail
cd "$(dirname "$0")/.."
ENV_FILE="${PATATAS_JLINK_ENV_FILE:-config/jlink-trim.env}"
[ -f "$ENV_FILE" ] || { echo "FAIL config not found: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

# Concrete modules a Leaf+Geyser+plugins image must resolve.
# java.se in the config list expands to most of these; the
# release file lists resolved modules, so verify these names.
REQUIRED="java.base java.compiler java.desktop java.instrument java.logging java.management java.naming java.net.http java.prefs java.scripting java.sql java.xml jdk.charsets jdk.crypto.ec jdk.localedata jdk.management jdk.unsupported jdk.zipfs"

in_list() { # <csv-or-space list> <item>
  case ",${1// /,}," in *",$2,"*) return 0 ;; *) return 1 ;; esac
}

validate_list() { # <label> <csv>
  local label="$1" csv="$2" m seen=" "
  [ -n "$csv" ] || { echo "FAIL $label empty" >&2; return 1; }
  local IFS=','
  for m in $csv; do
    if ! printf '%s' "$m" | grep -qE '^[a-z][a-z0-9]*(\.[a-z][a-z0-9]*)*$'; then
      echo "FAIL $label malformed module: $m" >&2; return 1
    fi
    case "$seen" in *" $m "*) echo "FAIL $label duplicate module: $m" >&2; return 1 ;; esac
    seen="$seen$m "
  done
}

check() {
  case "${PATATAS_JLINK_TRIM:-}" in
    off|on) ;;
    *) echo "FAIL PATATAS_JLINK_TRIM must be off|on, got: ${PATATAS_JLINK_TRIM:-<unset>}" >&2; return 1 ;;
  esac
  validate_list PATATAS_JLINK_MODULES "${PATATAS_JLINK_MODULES:-}"
  validate_list PATATAS_JLINK_FORBIDDEN "${PATATAS_JLINK_FORBIDDEN:-}"
  local m
  local IFS=','
  for m in $PATATAS_JLINK_MODULES; do
    if in_list "$PATATAS_JLINK_FORBIDDEN" "$m"; then
      echo "FAIL module both shipped and forbidden: $m" >&2; return 1
    fi
  done
  IFS=' ' # REQUIRED is space-separated; undo the csv IFS above
  # Required coverage: java.se covers the java.* set; the jdk.*
  # required modules must be named explicitly in the list.
  if ! in_list "$PATATAS_JLINK_MODULES" "java.se"; then
    for m in $REQUIRED; do
      case "$m" in java.*)
        in_list "$PATATAS_JLINK_MODULES" "$m" || {
          echo "FAIL no java.se and required module missing from list: $m" >&2; return 1; } ;;
      esac
    done
  fi
  for m in $REQUIRED; do
    case "$m" in jdk.*)
      in_list "$PATATAS_JLINK_MODULES" "$m" || {
        echo "FAIL required module missing from list: $m" >&2; return 1; } ;;
    esac
  done
  case "${PATATAS_JLINK_COMPRESS:-}" in
    ""|0|1|2) ;;
    *) echo "FAIL PATATAS_JLINK_COMPRESS must be empty|0|1|2, got: $PATATAS_JLINK_COMPRESS" >&2; return 1 ;;
  esac
  if [ "$PATATAS_JLINK_TRIM" = "on" ]; then
    printf '%s' "${PATATAS_JLINK_BASELINE_SHA256:-}" | grep -qE '^[0-9a-f]{64}$' || {
      echo "FAIL PATATAS_JLINK_BASELINE_SHA256 unpinned/invalid while on (sha256 of sorted stock --list-modules)" >&2; return 1; }
    [ "${PATATAS_JLINK_SMOKE:-}" = "leaf+geyser+plugins" ] || {
      echo "FAIL PATATAS_JLINK_SMOKE must be leaf+geyser+plugins while on (trimmed image smoke first)" >&2; return 1; }
    echo "OK jlink trim ON (modules pinned, baseline pinned, smoke attested)"
  else
    echo "OK jlink trim OFF (default): stock full image, no trimmed image built/shipped"
  fi
}

plan() {
  check >/dev/null
  cat <<EOF
PLAN ONLY — nothing is built or downloaded here.
  state:    PATATAS_JLINK_TRIM=$PATATAS_JLINK_TRIM (off = recipe unchanged)
  baseline: on the stock Patatas image that boots Leaf today:
              java --list-modules | cut -d@ -f1 | sort
            sha256 of that sorted list -> PATATAS_JLINK_BASELINE_SHA256
  build:    recipe image step only, with the TARGET aarch64
            Android jmods from the same build (host jlink with
            host jmods would produce a glibc/x86 image):
              jlink --module-path <target-jmods> \\
                    --add-modules $PATATAS_JLINK_MODULES \\
                    --no-header-files --no-man-pages \\
                    ${PATATAS_JLINK_COMPRESS:+--compress=$PATATAS_JLINK_COMPRESS }--output <trimmed-jre>
            No march/LSE/crypto flags: module trim is class
            selection, CPU features stay runtime-detected
            (Kirin 710 ARMv8.0 safe).
  verify:   scripts/jlink-trim.sh --verify-dir <trimmed-jre> --require
            plus scripts/verify-jre-artifact.sh on the same dir.
  smoke:    Leaf to Done + Geyser ready + test plugins
            (BufferedImage map, JDBC, TLS/EC, runtime-compile
            if jdk.compiler ever dropped) on Honor 8X, then
            size + cold-boot + idle-RSS A/B vs stock image.
            Only then flip on + pins in the same change.
  note:     strip-runtime.sh still applies after (tools/files);
            it cannot shrink lib/modules, this gate can.
EOF
}

verify_dir() {
  local dir="${1:-}" require="${2:-}"
  [ -n "$dir" ] || { echo "usage: jlink-trim.sh --verify-dir <jre-dir> [--require]" >&2; return 2; }
  [ -d "$dir" ] || { echo "FAIL verify dir not found: $dir" >&2; return 1; }
  check >/dev/null
  local mods=""
  [ -f "$dir/release" ] && mods="$(sed -n 's/^MODULES="\(.*\)"$/\1/p' "$dir/release" | head -1)"
  if [ -z "$mods" ]; then
    if [ "$PATATAS_JLINK_TRIM" = "on" ] || [ "$require" = "--require" ]; then
      echo "FAIL no MODULES in $dir/release; trimmed image unverifiable" >&2; return 1
    fi
    echo "UNVERIFIABLE $dir: no release MODULES (off, not required; no trim claimed)"
    return 0
  fi
  # release MODULES is space-separated.
  validate_list "release MODULES" "${mods// /,}"
  local m fail=0 candidates=""
  for m in ${PATATAS_JLINK_FORBIDDEN//,/ }; do
    in_list "$mods" "$m" && candidates="$candidates $m"
  done
  if [ "$PATATAS_JLINK_TRIM" = "on" ] || [ "$require" = "--require" ]; then
    for m in $REQUIRED; do
      in_list "$mods" "$m" || { echo "FAIL required module absent from image: $m" >&2; fail=1; }
    done
    [ -n "$candidates" ] && { echo "FAIL forbidden modules in trimmed image:$candidates" >&2; fail=1; }
    [ "$fail" -eq 0 ] && echo "OK trimmed image modules verified in $dir (required present, forbidden absent)"
    return "$fail"
  fi
  echo "BASELINE $dir: stock image, trim candidates present:${candidates:- none} (off; no trim claimed)"
}

case "${1:---check}" in
  --check) check ;;
  --plan) plan ;;
  --modules)
    check >/dev/null
    [ "$PATATAS_JLINK_TRIM" = "on" ] && printf '%s\n' "$PATATAS_JLINK_MODULES" || true ;;
  --verify-dir) verify_dir "${2:-}" "${3:-}" ;;
  *) echo "usage: jlink-trim.sh [--check|--plan|--modules|--verify-dir <dir> [--require]]" >&2; exit 2 ;;
esac

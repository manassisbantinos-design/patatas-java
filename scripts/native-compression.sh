#!/usr/bin/env bash
# Patatas native compression gate: libdeflate + zstd for Android
# bionic ARM64. Design: docs/NATIVE-COMPRESSION.md.
#
# Honest status: this script builds NOTHING and downloads
# NOTHING. No libdeflate.so / libzstd.so exists in this repo or
# in the JRE artifact yet, and nothing loads one. What exists is
# the fail-loud gate the future build must pass, so a glibc .so,
# an x86_64 .so, or an ARMv8.2-flagged build can never slip into
# the artifact and SIGILL / fail-to-load on a Kirin 710 phone.
#
# Usage:
#   native-compression.sh --check
#       Validate config/native-compression.env. Default off =
#       pass (absent is the expected state). On without pinned
#       version+SHA-256, or with any non-baseline CFLAGS, = fail.
#   native-compression.sh --plan
#       Print the exact future build plan (target, flags, output
#       paths, verify steps). Builds/downloads nothing.
#   native-compression.sh --verify-dir <dir> [--require]
#       Verify libdeflate.so + libzstd.so under <dir>: AArch64
#       DYN ELF, DT_NEEDED bionic libc.so (never libc.so.6 /
#       libstdc++.so.6), no GLIBC_ symbol versions, expected
#       exported symbols. Missing libs: pass only when config is
#       off AND --require is absent (reported as ABSENT, never
#       as present); otherwise fail loud. A present-but-wrong
#       .so fails even when off.
#
# Test hook: PATATAS_NATIVE_ENV_FILE overrides the config path
# (used by scripts/test-native-compression.sh fixtures only).
set -euo pipefail
cd "$(dirname "$0")/.."
ENV_FILE="${PATATAS_NATIVE_ENV_FILE:-config/native-compression.env}"
[ -f "$ENV_FILE" ] || { echo "FAIL config not found: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

check() {
  case "${PATATAS_NATIVE_COMPRESSION:-}" in
    off|on) ;;
    *) echo "FAIL PATATAS_NATIVE_COMPRESSION must be off|on, got: ${PATATAS_NATIVE_COMPRESSION:-<unset>}" >&2; return 1 ;;
  esac
  if [ "${PATATAS_NATIVE_ANDROID_API:-}" != "24" ]; then
    echo "FAIL PATATAS_NATIVE_ANDROID_API must be 24 (matches JRE build), got: ${PATATAS_NATIVE_ANDROID_API:-<unset>}" >&2
    return 1
  fi
  # Strict allowlist, same rule as scripts/arm-flags.sh: any
  # march bump / +lse / +crypto / -mcpu is a SIGILL risk on
  # ARMv8.0 (Kirin 710). libdeflate/zstd runtime-dispatch CPU
  # features internally; compiler flags must not force them.
  if [ "${PATATAS_NATIVE_CFLAGS:-}" != "-O2 -moutline-atomics" ]; then
    echo "FAIL PATATAS_NATIVE_CFLAGS must be exactly '-O2 -moutline-atomics'," >&2
    echo "got: ${PATATAS_NATIVE_CFLAGS:-<unset>}" >&2
    return 1
  fi
  if [ "$PATATAS_NATIVE_COMPRESSION" = "on" ]; then
    local pair name ver sha rest
    for pair in "LIBDEFLATE:${PATATAS_LIBDEFLATE_VERSION:-}:${PATATAS_LIBDEFLATE_SHA256:-}" \
                "ZSTD:${PATATAS_ZSTD_VERSION:-}:${PATATAS_ZSTD_SHA256:-}"; do
      name="${pair%%:*}"; rest="${pair#*:}"; ver="${rest%%:*}"; sha="${rest#*:}"
      if ! printf '%s' "$ver" | grep -qE '^[0-9]+\.[0-9]+(\.[0-9]+)?$'; then
        echo "FAIL $name version unpinned/invalid while on: '${ver}' (pin from upstream release, no guessing)" >&2
        return 1
      fi
      if ! printf '%s' "$sha" | grep -qE '^[0-9a-f]{64}$'; then
        echo "FAIL $name SHA-256 unpinned/invalid while on (need 64 lowercase hex of source tarball)" >&2
        return 1
      fi
    done
    echo "OK native compression ON, pinned: libdeflate $PATATAS_LIBDEFLATE_VERSION, zstd $PATATAS_ZSTD_VERSION, api $PATATAS_NATIVE_ANDROID_API, CFLAGS: $PATATAS_NATIVE_CFLAGS"
  else
    echo "OK native compression OFF (default): no .so built/shipped/loaded; CFLAGS baseline: $PATATAS_NATIVE_CFLAGS"
  fi
}

plan() {
  check >/dev/null
  cat <<EOF
PLAN ONLY — nothing is built or downloaded by this script.
  target:   aarch64-linux-android$PATATAS_NATIVE_ANDROID_API (bionic, ARMv8.0-safe)
  compiler: recipe-pinned NDK clang (same NDK as the JRE build;
            record its rNN in config/versions.env first)
  CFLAGS:   $PATATAS_NATIVE_CFLAGS
            (no -march bump, no +lse/+crypto/-mcpu: Kirin 710
            is ARMv8.0; libs runtime-dispatch features internally)
  sources:  libdeflate + zstd upstream tarballs, version+SHA-256
            pinned in config/native-compression.env BEFORE the
            flip to on; verify sha256sum before compiling
  outputs:  lib/patatas-native/libdeflate.so
            lib/patatas-native/libzstd.so
            (staging only: no consumer loads these yet; app/Leaf
            System.load wiring is a separate, later change)
  gate:     scripts/native-compression.sh --verify-dir <jre-dir> --require
            must pass in CI, then phone load test on Honor 8X
            (dlopen + one compress/decompress round-trip) and
            A/B (chunk save/load MSPT) before any gain is claimed
  state:    compression=$PATATAS_NATIVE_COMPRESSION; .so files ABSENT until a CI run produces and verifies them
EOF
}

verify_one() { # <file> <expected-export-symbol>
  local f="$1" sym="$2" hdr needed
  [ -s "$f" ] || { echo "FAIL empty/missing: $f" >&2; return 1; }
  command -v readelf >/dev/null || { echo "FAIL readelf not available; cannot verify $f" >&2; return 1; }
  hdr="$(readelf -h "$f" 2>/dev/null)" || { echo "FAIL not an ELF file: $f" >&2; return 1; }
  printf '%s\n' "$hdr" | grep -q 'Machine:.*AArch64' \
    || { echo "FAIL $f is not AArch64:" >&2; printf '%s\n' "$hdr" | grep 'Machine:' >&2; return 1; }
  printf '%s\n' "$hdr" | grep -q 'Type:.*DYN' \
    || { echo "FAIL $f is not a shared object (DYN)" >&2; return 1; }
  needed="$(readelf -d "$f" 2>/dev/null | grep 'NEEDED' || true)"
  printf '%s\n' "$needed" | grep -q '\[libc\.so\]' \
    || { echo "FAIL $f DT_NEEDED lacks bionic [libc.so]:" >&2; printf '%s\n' "$needed" >&2; return 1; }
  if printf '%s\n' "$needed" | grep -qE '\[(libc\.so\.6|libstdc\+\+\.so\.6|libgcc_s\.so)'; then
    echo "FAIL $f links glibc/libstdc++ (will not load on Android bionic):" >&2
    printf '%s\n' "$needed" >&2; return 1
  fi
  if command -v nm >/dev/null && nm -D "$f" 2>/dev/null | grep -q 'GLIBC_'; then
    echo "FAIL $f carries GLIBC_ symbol versions (glibc build, not bionic)" >&2
    return 1
  fi
  if command -v nm >/dev/null; then
    nm -D --defined-only "$f" 2>/dev/null | grep -qw "$sym" \
      || { echo "FAIL $f does not export $sym (wrong/truncated lib?)" >&2; return 1; }
  fi
  echo "OK $f (AArch64 DYN, bionic libc.so, exports $sym)"
}

verify_dir() {
  local dir="${1:?usage: native-compression.sh --verify-dir <dir> [--require]}"
  local require="${2:-}"
  check >/dev/null
  [ -d "$dir" ] || { echo "FAIL verify dir not found: $dir" >&2; return 1; }
  local fail=0 spec name sym found count
  for spec in "libdeflate.so:libdeflate_alloc_compressor" "libzstd.so:ZSTD_compress"; do
    name="${spec%%:*}"; sym="${spec#*:}"
    found="$(find "$dir" -name "$name" -type f | sort)"
    count="$(printf '%s' "$found" | grep -c . || true)"
    if [ -z "$found" ]; then
      if [ "$PATATAS_NATIVE_COMPRESSION" = "on" ] || [ "$require" = "--require" ]; then
        echo "FAIL $name ABSENT under $dir but compression is required/on; refusing to pretend it shipped" >&2
        fail=1
      else
        echo "ABSENT $name under $dir (compression off; expected, not a pass for the lib itself)"
      fi
      continue
    fi
    if [ "$count" -gt 1 ]; then
      echo "FAIL multiple $name under $dir (ambiguous which one loads):" >&2
      printf '%s\n' "$found" >&2; fail=1; continue
    fi
    verify_one "$found" "$sym" || fail=1
  done
  return "$fail"
}

case "${1:-}" in
  --check) check ;;
  --plan) plan ;;
  --verify-dir) verify_dir "${2:-}" "${3:-}" ;;
  *) echo "usage: native-compression.sh [--check|--plan|--verify-dir <dir> [--require]]" >&2; exit 2 ;;
esac

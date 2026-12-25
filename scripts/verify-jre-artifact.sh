#!/usr/bin/env bash
# Verify an extracted Patatas Java (Android ARM64 / bionic) JRE artifact.
#
# Usage:
#   verify-jre-artifact.sh <extracted-jre-dir>
#
# Example (CI artifact tarball, after download):
#   mkdir -p /tmp/jre-check && tar -xf jre25-*.tar.xz -C /tmp/jre-check
#   scripts/verify-jre-artifact.sh /tmp/jre-check
# If the tarball wraps everything in one top folder, that folder is
# auto-detected (reported as INFO) when <dir>/bin/java is absent.
#
# Hard FAIL (exit nonzero): missing/non-executable bin/java, bin/java or
# lib/server/libjvm.so not an AArch64 ELF, a glibc interpreter
# (ld-linux*) or glibc DT_NEEDED (libc.so.6) on bin/java/libjvm.so,
# missing/empty lib/server/libjvm.so, or ELF arch unverifiable
# (neither readelf nor file available / unparseable).
# WARN only: no PT_INTERP, unexpected non-bionic interpreter,
# missing lib/modules, missing lib/libc++_shared.so (the PatatasMC app
# bundles it in jniLibs; see verify.sh), unknown module count.
#
# This is a static check: it never executes the artifact's bin/java
# (an AArch64 bionic binary cannot run on an x86_64 CI host anyway).
# Boot/TPS proof still needs the phone test (docs/BENCHMARK.md).
set -uo pipefail
export LC_ALL=C

usage() { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") usage >&2; exit 2 ;;
esac
[ $# -eq 1 ] || { echo "extra arguments: $*" >&2; usage >&2; exit 2; }

PASSES=0 FAILS=0 WARNS=0
pass() { PASSES=$((PASSES + 1)); echo "PASS $*"; }
fail() { FAILS=$((FAILS + 1)); echo "FAIL $*"; }
warn() { WARNS=$((WARNS + 1)); echo "WARN $*"; }
info() { echo "INFO $*"; }

JRE_IN="$1"
if [ ! -d "$JRE_IN" ]; then
  fail "not a directory: $JRE_IN"
  echo "RESULT FAIL (passes=$PASSES fails=$FAILS warns=$WARNS)"
  exit 1
fi
JRE="$(cd -P "$JRE_IN" && pwd)"
info "jre dir: $JRE"

# Tarball wrapper folder: exactly one child dir containing bin/java.
if [ ! -e "$JRE/bin/java" ]; then
  nested=()
  for child in "$JRE"/*/; do
    [ -e "${child}bin/java" ] && nested+=("${child%/}")
  done
  if [ "${#nested[@]}" -eq 1 ]; then
    JRE="${nested[0]}"
    info "using nested JRE root: $JRE"
  fi
fi

# --- bin/java exists + executable -------------------------------------------
JAVA="$JRE/bin/java"
JAVA_OK=0
if [ -e "$JAVA" ] || [ -L "$JAVA" ]; then
  if [ ! -e "$JAVA" ]; then
    fail "bin/java is a broken symlink -> $(readlink "$JAVA" 2>/dev/null || echo '?')"
  elif [ ! -s "$JAVA" ]; then
    fail "bin/java exists but is empty"
  elif [ ! -x "$JAVA" ]; then
    fail "bin/java exists but is not executable (chmod +x lost in packaging?)"
  else
    pass "bin/java exists and is executable ($(stat -c %s "$JAVA" 2>/dev/null || echo '?') bytes)"
    JAVA_OK=1
  fi
else
  fail "bin/java missing"
fi

# --- ELF helpers --------------------------------------------------------------
have_readelf=0; command -v readelf >/dev/null 2>&1 && have_readelf=1
have_file=0;    command -v file    >/dev/null 2>&1 && have_file=1

# check_aarch64 <path> <label>: PASS/FAIL line; returns 0 iff AArch64 ELF.
check_aarch64() {
  local path="$1" label="$2" machine="" fileout=""
  if [ "$have_readelf" -eq 1 ]; then
    machine="$(readelf -h "$path" 2>/dev/null \
      | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p' | head -1)"
    if [ -n "$machine" ]; then
      if [ "$machine" = "AArch64" ]; then
        pass "$label ELF machine is AArch64"
        return 0
      fi
      fail "$label ELF machine is '$machine', expected AArch64"
      return 1
    fi
    fail "$label is not a parseable ELF (readelf -h failed)"
    return 1
  fi
  if [ "$have_file" -eq 1 ]; then
    fileout="$(file -b "$path" 2>/dev/null || true)"
    case "$fileout" in
      *ELF*"ARM aarch64"*) pass "$label ELF machine is AArch64 (file: $fileout)"; return 0 ;;
      *ELF*) fail "$label ELF but not AArch64 (file: $fileout)"; return 1 ;;
      *) fail "$label is not an ELF (file: ${fileout:-unknown})"; return 1 ;;
    esac
  fi
  fail "$label ELF arch unverifiable: neither readelf nor file installed"
  return 1
}

# needed_libs <path>: DT_NEEDED list, one per line (readelf only).
needed_libs() {
  [ "$have_readelf" -eq 1 ] || return 0
  readelf -dW "$1" 2>/dev/null \
    | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p'
}

# check_no_glibc_needed <path> <label>
check_no_glibc_needed() {
  local path="$1" label="$2" needed bad=""
  needed="$(needed_libs "$path")"
  [ -n "$needed" ] || return 0
  bad="$(printf '%s\n' "$needed" \
    | grep -E '^(libc\.so\.6|libstdc\+\+\.so\.6|libm\.so\.6|libpthread\.so\.0|libdl\.so\.2|ld-linux.*)$' \
    || true)"
  if [ -n "$bad" ]; then
    fail "$label links glibc libraries: $(printf '%s' "$bad" | tr '\n' ' ') (expected bionic libc.so)"
  else
    pass "$label DT_NEEDED has no glibc libraries ($(printf '%s' "$needed" | tr '\n' ' ' | sed 's/ $//'))"
  fi
}

if [ "$JAVA_OK" -eq 1 ]; then
  check_aarch64 "$JAVA" "bin/java" || true

  # Interpreter: Android bionic = /system/bin/linker64.
  interp=""
  if [ "$have_readelf" -eq 1 ]; then
    interp="$(readelf -lW "$JAVA" 2>/dev/null \
      | sed -n 's/.*Requesting program interpreter: \(.*\)\].*/\1/p' | head -1)"
  elif [ "$have_file" -eq 1 ]; then
    interp="$(file -b "$JAVA" 2>/dev/null \
      | sed -n 's/.*interpreter \([^,]*\).*/\1/p' | head -1)"
  fi
  info "bin/java interpreter: ${interp:-<none>}"
  case "$interp" in
    /system/bin/linker64)
      pass "bin/java interpreter is Android bionic linker64" ;;
    *ld-linux*|*ld64.so*|/lib64/*|/lib/*glibc*|*musl*)
      fail "bin/java interpreter '$interp' is glibc/musl, not Android bionic (/system/bin/linker64)" ;;
    "")
      if [ "$have_readelf" -eq 1 ] || [ "$have_file" -eq 1 ]; then
        warn "bin/java has no PT_INTERP (static? unexpected for Android OpenJDK launcher)"
      else
        warn "bin/java interpreter unverifiable: neither readelf nor file installed"
      fi ;;
    *)
      warn "bin/java interpreter '$interp' is not /system/bin/linker64 (not glibc, but unexpected)" ;;
  esac
  check_no_glibc_needed "$JAVA" "bin/java"
fi

# --- lib/server/libjvm.so -----------------------------------------------------
LIBJVM="$JRE/lib/server/libjvm.so"
if [ -s "$LIBJVM" ]; then
  pass "lib/server/libjvm.so present ($(stat -c %s "$LIBJVM" 2>/dev/null || echo '?') bytes)"
  check_aarch64 "$LIBJVM" "lib/server/libjvm.so" || true
  check_no_glibc_needed "$LIBJVM" "lib/server/libjvm.so"
else
  fail "lib/server/libjvm.so missing or empty"
fi

# --- Soft expectations ----------------------------------------------------------
if [ -s "$JRE/lib/libc++_shared.so" ]; then
  pass "lib/libc++_shared.so present"
else
  warn "no lib/libc++_shared.so (app must bundle it in jniLibs; see verify.sh)"
fi
[ -s "$JRE/lib/libjava.so" ] \
  && pass "lib/libjava.so present" \
  || warn "lib/libjava.so missing or empty"

# --- release file identity ------------------------------------------------------
if [ -f "$JRE/release" ]; then
  for key in JAVA_VERSION IMPLEMENTOR OS_ARCH LIBC; do
    val="$(sed -n "s/^$key=\"\\(.*\\)\"$/\\1/p" "$JRE/release" | head -1)"
    [ -n "$val" ] && info "release $key=$val"
  done
else
  warn "no release file (version/vendor unverifiable from artifact)"
fi

# --- Modules ----------------------------------------------------------------------
if [ -e "$JRE/lib/modules" ]; then
  mod_size="$(stat -c %s "$JRE/lib/modules" 2>/dev/null || echo 0)"
  info "lib/modules present ($mod_size bytes)"
  count=""
  # Preferred: MODULES="..." in the release file (no execution needed).
  if [ -f "$JRE/release" ]; then
    mods="$(sed -n 's/^MODULES="\(.*\)"$/\1/p' "$JRE/release" | head -1)"
    [ -n "$mods" ] && count="$(printf '%s' "$mods" | wc -w | tr -d ' ')"
    [ -n "$count" ] && [ "$count" -gt 0 ] \
      && info "modules count: $count (from release MODULES)"
  fi
  # Exploded image: lib/modules as a directory of module dirs.
  if [ -z "${count:-}" ] || [ "${count:-0}" -eq 0 ]; then
    if [ -d "$JRE/lib/modules" ]; then
      count="$(find "$JRE/lib/modules" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')"
      info "modules count: $count (exploded lib/modules entries)"
    elif command -v jimage >/dev/null 2>&1; then
      count="$(jimage list "$JRE/lib/modules" 2>/dev/null \
        | grep -c '^Module:' || true)"
      if [ -n "$count" ] && [ "$count" -gt 0 ]; then
        info "modules count: $count (host jimage list)"
      else
        warn "modules count unknown (jimage list gave no modules; version mismatch?)"
      fi
    else
      warn "modules count unknown (no release MODULES, no host jimage; lib/modules is a jimage file)"
    fi
  fi
else
  warn "lib/modules missing (not a modular image, or stripped wrongly; see strip-runtime.sh)"
fi

# --- Size + top entries -------------------------------------------------------------
total_kib="$(du -sk "$JRE" 2>/dev/null | awk '{print $1}')"
if [ -n "$total_kib" ]; then
  info "total size: $total_kib KiB ($(awk -v k="$total_kib" 'BEGIN{printf "%.1f", k/1024}') MiB), $(find "$JRE" -type f | wc -l | tr -d ' ') files, $(find "$JRE" -type l | wc -l | tr -d ' ') symlinks"
  if [ -n "$(find "$JRE" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
    info "top entries by size:"
    find "$JRE" -mindepth 1 -maxdepth 1 -print0 2>/dev/null \
      | xargs -0 du -sk 2>/dev/null | sort -rn | head -10 \
      | while read -r kib path; do
          printf 'INFO   %10s KiB  %s\n' "$kib" "${path#"$JRE"/}"
        done
  fi
else
  warn "could not measure total size with du"
fi

echo "RESULT $([ "$FAILS" -eq 0 ] && echo PASS || echo FAIL) (passes=$PASSES fails=$FAILS warns=$WARNS)"
[ "$FAILS" -eq 0 ]

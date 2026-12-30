#!/usr/bin/env bash
# Verify an extracted Patatas Java (Android bionic) JRE artifact.
#
# Usage:
#   verify-jre-artifact.sh [--arch aarch64|arm32] [<extracted-jre-dir>]
# Default --arch aarch64 (unchanged historical behaviour).
# --arch arm32: ELF32 ARM (armeabi-v7a), interpreter
# /system/bin/linker (NOT linker64: a 32-bit-OS phone has no
# linker64 for this binary), release OS_ARCH arm/aarch32.
# For 64-bit-CPU phones locked to a 32-bit OS; heap is capped
# by the 32-bit address space (~2-3 GB usable, app-side cap),
# this script makes no performance/gain claim.
# With no argument (CI gate), auto-detects /tmp/jre-check or a
# jre25-*.tar.xz tarball (./, reference-build/, ../reference-build/)
# and extracts it to a temp dir for verification.
#
# Example (CI artifact tarball, after download):
#   mkdir -p /tmp/jre-check && tar -xf jre25-*.tar.xz -C /tmp/jre-check
#   scripts/verify-jre-artifact.sh /tmp/jre-check
# If the tarball wraps everything in one top folder, that folder is
# auto-detected (reported as INFO) when <dir>/bin/java is absent.
#
# Hard FAIL (exit nonzero): missing/non-executable bin/java; bin/java,
# lib/server/libjvm.so, lib/libjava.so, lib/libjli.so (or lib/jli/) or
# any other shipped .so not an ELF of the selected arch (AArch64
# ELF64, or ARM ELF32 with --arch arm32); a glibc interpreter
# (ld-linux*) or glibc DT_NEEDED (libc.so.6) on any of those; missing/
# empty required libs or empty lib/modules file; release JAVA_VERSION
# not 25* or OS_ARCH not aarch64/arm64 when present; ELF arch
# unverifiable (neither readelf
# nor file available / unparseable). One wrong-arch .so only crashes
# when that library loads on the phone, so the whole tree is scanned.
# WARN only: no PT_INTERP, unexpected non-bionic interpreter,
# missing lib/modules, missing lib/libc++_shared.so (the PatatasMC app
# bundles it in jniLibs; see verify.sh), unknown module count, and
# DT_NEEDED unverifiable when readelf is absent (file-only mode can
# check ELF arch/interpreter but not linked libraries).
#
# This is a static check: it never executes the artifact's bin/java
# (an ARM bionic binary cannot run on an x86_64 CI host anyway).
# Boot/TPS proof still needs the phone test (docs/BENCHMARK.md).
set -uo pipefail
export LC_ALL=C

usage() { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; }

ARCH=aarch64
_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --arch) [ $# -ge 2 ] || { echo "--arch needs a value" >&2; exit 2; }
            ARCH="$2"; shift 2 ;;
    --arch=*) ARCH="${1#--arch=}"; shift ;;
    *) _args+=("$1"); shift ;;
  esac
done
set -- "${_args[@]+"${_args[@]}"}"
case "$ARCH" in
  aarch64) EXPECT_MACHINE=AArch64; EXPECT_CLASS=ELF64
           EXPECT_INTERP=/system/bin/linker64; EXPECT_FILE='ARM aarch64' ;;
  arm32)   EXPECT_MACHINE=ARM; EXPECT_CLASS=ELF32
           EXPECT_INTERP=/system/bin/linker; EXPECT_FILE='ARM,' ;;
  *) echo "unknown --arch '$ARCH' (aarch64|arm32)" >&2; exit 2 ;;
esac
[ $# -le 1 ] || { echo "extra arguments: $*" >&2; usage >&2; exit 2; }
if [ $# -eq 0 ]; then
  # -L too: a broken-symlink bin/java must route to the explicit
  # broken-symlink FAIL below, not fall through to "no tarball found".
  if [ -e /tmp/jre-check/bin/java ] || [ -L /tmp/jre-check/bin/java ] \
     || ls -d /tmp/jre-check/*/bin/java >/dev/null 2>&1; then
    set -- /tmp/jre-check
  else
    tarball=""
    for cand in ./jre25-*.tar.xz reference-build/jre25-*.tar.xz ../reference-build/jre25-*.tar.xz; do
      [ -f "$cand" ] && { tarball="$cand"; break; }
    done
    [ -n "$tarball" ] || { echo "no arg and no jre25-*.tar.xz found (./, reference-build/, ../reference-build/)" >&2; usage >&2; exit 2; }
    tmpdir="$(mktemp -d)" || exit 2
    trap 'rm -rf "$tmpdir"' EXIT
    # Fail closed on a hostile/corrupt tarball before extracting:
    # absolute or .. entry names, device/fifo entries, and symlink/
    # hardlink targets that are absolute or climb out with ../ must
    # never land outside the temp dir (GNU tar strips some of this,
    # other tars do not -- do not rely on the local tar's mood).
    # Legit JRE symlinks are relative and stay inside the tree.
    # Resolve each entry/link target against its own directory:
    # legit JRE symlinks climb with ../ but stay inside the tree
    # (lib/server/x -> ../x); only targets escaping the root, absolute
    # paths and device/fifo entries are unsafe. (CI39: the old grep
    # rejected every ../ link target and failed the real artifact.)
    python3 - "$tarball" <<'PYEOF' || {
import os, sys, tarfile
def inside(path):
    path = os.path.normpath(path)
    return path != ".." and not path.startswith("../") and not os.path.isabs(path)
try:
    tf = tarfile.open(sys.argv[1], "r:xz")
    for m in tf:
        if m.isdev() or m.isfifo() or not inside(m.name):
            print(f"unsafe tar entry: {m.name}", file=sys.stderr); sys.exit(1)
        if m.issym() or m.islnk():
            base = os.path.dirname(m.name) if m.issym() else ""
            if os.path.isabs(m.linkname) or not inside(os.path.join(base, m.linkname)):
                print(f"unsafe tar link: {m.name} -> {m.linkname}", file=sys.stderr); sys.exit(1)
except SystemExit:
    raise
except Exception as e:
    print(f"cannot list tarball: {e}", file=sys.stderr); sys.exit(1)
PYEOF
      echo "FAIL unsafe tar entry (absolute/.. path, device/fifo, or escaping link target): $tarball" >&2
      exit 2
    }
    echo "INFO auto-extracting $tarball -> $tmpdir"
    tar --no-same-owner -xJf "$tarball" -C "$tmpdir" || { echo "extract failed: $tarball" >&2; exit 2; }
    set -- "$tmpdir"
  fi
fi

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

# check_arch <path> <label>: PASS/FAIL; 0 iff ELF of $ARCH
# (machine AND class: an ELF64 ARM or ELF32 AArch64 header is
# a packaging mix-up, not a runnable artifact either way).
check_arch() {
  local path="$1" label="$2" machine="" class="" fileout="" hdr=""
  if [ "$have_readelf" -eq 1 ]; then
    hdr="$(readelf -h "$path" 2>/dev/null || true)"
    machine="$(printf '%s\n' "$hdr" \
      | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p' | head -1)"
    class="$(printf '%s\n' "$hdr" \
      | sed -n 's/^[[:space:]]*Class:[[:space:]]*//p' | head -1)"
    if [ -n "$machine" ]; then
      if [ "$machine" = "$EXPECT_MACHINE" ] && [ "$class" = "$EXPECT_CLASS" ]; then
        pass "$label ELF machine is $EXPECT_MACHINE ($EXPECT_CLASS)"
        return 0
      fi
      fail "$label ELF is '$machine/$class', expected $EXPECT_MACHINE/$EXPECT_CLASS (--arch $ARCH)"
      return 1
    fi
    fail "$label is not a parseable ELF (readelf -h failed)"
    return 1
  fi
  if [ "$have_file" -eq 1 ]; then
    fileout="$(file -b "$path" 2>/dev/null || true)"
    case "$fileout" in
      *"$EXPECT_CLASS"*"$EXPECT_FILE"*)
        pass "$label ELF machine is $EXPECT_MACHINE (file: $fileout)"; return 0 ;;
      *ELF*) fail "$label ELF but not $EXPECT_MACHINE/$EXPECT_CLASS (file: $fileout)"; return 1 ;;
      *) fail "$label is not an ELF (file: ${fileout:-unknown})"; return 1 ;;
    esac
  fi
  fail "$label ELF arch unverifiable: neither readelf nor file installed"
  return 1
}
check_aarch64() { check_arch "$@"; }

# needed_libs <path>: DT_NEEDED list, one per line (readelf only).
needed_libs() {
  [ "$have_readelf" -eq 1 ] || return 0
  readelf -dW "$1" 2>/dev/null \
    | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p'
}

# check_no_glibc_needed <path> <label>
dt_needed_warned=0
check_no_glibc_needed() {
  local path="$1" label="$2" needed bad=""
  if [ "$have_readelf" -ne 1 ]; then
    # file-only mode: never silently imply the glibc check ran.
    if [ "$dt_needed_warned" -eq 0 ]; then
      warn "DT_NEEDED unverifiable: readelf not installed (glibc library check skipped)"
      dt_needed_warned=1
    fi
    return 0
  fi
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

  # Interpreter: Android bionic = /system/bin/linker64 (aarch64)
  # or /system/bin/linker (arm32).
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
    "$EXPECT_INTERP")
      pass "bin/java interpreter is Android bionic $EXPECT_INTERP" ;;
    /system/bin/linker|/system/bin/linker64)
      # Right family, wrong width: on a 32-bit-OS phone an
      # arm32 binary naming linker64 simply does not exec.
      if [ "$ARCH" = arm32 ]; then
        fail "bin/java interpreter '$interp' is the 64-bit linker, expected /system/bin/linker for arm32"
      else
        warn "bin/java interpreter '$interp' is not /system/bin/linker64 (not glibc, but unexpected)"
      fi ;;
    *ld-linux*|*ld64.so*|/lib64/*|/lib/*glibc*|*musl*)
      fail "bin/java interpreter '$interp' is glibc/musl, not Android bionic ($EXPECT_INTERP)" ;;
    "")
      if [ "$have_readelf" -eq 1 ] || [ "$have_file" -eq 1 ]; then
        warn "bin/java has no PT_INTERP (static? unexpected for Android OpenJDK launcher)"
      else
        warn "bin/java interpreter unverifiable: neither readelf nor file installed"
      fi ;;
    *)
      warn "bin/java interpreter '$interp' is not $EXPECT_INTERP (not glibc, but unexpected)" ;;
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
if [ -s "$JRE/lib/libjava.so" ]; then
  pass "lib/libjava.so present"
  check_aarch64 "$JRE/lib/libjava.so" "lib/libjava.so" || true
  check_no_glibc_needed "$JRE/lib/libjava.so" "lib/libjava.so"
else
  fail "lib/libjava.so missing or empty (app cache check requires it)"
fi
LIBJLI=""
for cand in lib/libjli.so lib/jli/libjli.so lib/aarch64/jli/libjli.so lib/arm/jli/libjli.so; do
  [ -s "$JRE/$cand" ] && { LIBJLI="$cand"; break; }
done
if [ -n "$LIBJLI" ]; then
  pass "$LIBJLI present"
  check_aarch64 "$JRE/$LIBJLI" "$LIBJLI" || true
  check_no_glibc_needed "$JRE/$LIBJLI" "$LIBJLI"
else
  fail "libjli.so missing (lib/, lib/jli/, lib/aarch64/jli/, lib/arm/jli/; JNI launcher needs it)"
fi

# --- Whole-tree native scan -----------------------------------------------------
# Required libs above get named PASS lines; every other .so is checked
# quietly and only failures are printed, with a summary count.
scan_total=0 scan_bad=0
while IFS= read -r -d '' so; do
  rel="${so#"$JRE"/}"
  case "$rel" in
    lib/server/libjvm.so|lib/libjava.so|"$LIBJLI") continue ;;
  esac
  scan_total=$((scan_total + 1))
  machine=""
  if [ "$have_readelf" -eq 1 ]; then
    hdr="$(readelf -h "$so" 2>/dev/null || true)"
    machine="$(printf '%s\n' "$hdr" \
      | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p' | head -1)"
    class="$(printf '%s\n' "$hdr" \
      | sed -n 's/^[[:space:]]*Class:[[:space:]]*//p' | head -1)"
    if [ "$machine" != "$EXPECT_MACHINE" ] || [ "$class" != "$EXPECT_CLASS" ]; then
      fail "$rel ELF is '${machine:-unparseable}/${class:-?}', expected $EXPECT_MACHINE/$EXPECT_CLASS"
      scan_bad=$((scan_bad + 1)); continue
    fi
    bad_needed="$(needed_libs "$so" \
      | grep -E '^(libc\.so\.6|libstdc\+\+\.so\.6|libm\.so\.6|libpthread\.so\.0|libdl\.so\.2|ld-linux.*)$' \
      || true)"
    if [ -n "$bad_needed" ]; then
      fail "$rel links glibc libraries: $(printf '%s' "$bad_needed" | tr '\n' ' ')"
      scan_bad=$((scan_bad + 1))
    fi
  elif [ "$have_file" -eq 1 ]; then
    case "$(file -b "$so" 2>/dev/null || true)" in
      *"$EXPECT_CLASS"*"$EXPECT_FILE"*) ;;
      *) fail "$rel is not a $EXPECT_MACHINE/$EXPECT_CLASS ELF"; scan_bad=$((scan_bad + 1)) ;;
    esac
  else
    fail "$rel ELF arch unverifiable: neither readelf nor file installed"
    scan_bad=$((scan_bad + 1))
  fi
done < <(find "$JRE" \( -type f -o -type l \) \( -name '*.so' -o -name '*.so.[0-9]*' \) -print0 2>/dev/null)
if [ "$have_readelf" -ne 1 ] && [ "$scan_total" -gt 0 ] \
   && [ "$dt_needed_warned" -eq 0 ]; then
  warn "DT_NEEDED unverifiable: readelf not installed (glibc library check skipped)"
  dt_needed_warned=1
fi
if [ "$scan_bad" -eq 0 ]; then
  if [ "$have_readelf" -eq 1 ]; then
    pass "native scan: $scan_total additional .so files all $EXPECT_MACHINE/$EXPECT_CLASS, no glibc DT_NEEDED"
  else
    pass "native scan: $scan_total additional .so files all $EXPECT_MACHINE/$EXPECT_CLASS (DT_NEEDED not checked, no readelf)"
  fi
else
  info "native scan: $scan_bad of $scan_total additional .so files failed (see FAIL lines)"
fi

# --- release file identity ------------------------------------------------------
if [ -f "$JRE/release" ]; then
  for key in JAVA_VERSION IMPLEMENTOR OS_ARCH LIBC; do
    val="$(sed -n "s/^$key=\"\\(.*\\)\"$/\\1/p" "$JRE/release" | head -1)"
    [ -n "$val" ] && info "release $key=$val"
  done
  rel_ver="$(sed -n 's/^JAVA_VERSION="\(.*\)"$/\1/p' "$JRE/release" | head -1)"
  case "$rel_ver" in
    25|25.*) pass "release JAVA_VERSION is 25 line ($rel_ver)" ;;
    "") warn "release JAVA_VERSION absent" ;;
    *) fail "release JAVA_VERSION '$rel_ver' is not the 25 line Leaf 26.1.2 needs" ;;
  esac
  rel_arch="$(sed -n 's/^OS_ARCH="\(.*\)"$/\1/p' "$JRE/release" | head -1)"
  if [ "$ARCH" = arm32 ]; then
    case "$rel_arch" in
      arm|aarch32) pass "release OS_ARCH is $rel_arch" ;;
      "") warn "release OS_ARCH absent" ;;
      *) fail "release OS_ARCH '$rel_arch' is not arm/aarch32 (--arch arm32)" ;;
    esac
  else
    case "$rel_arch" in
      aarch64|arm64) pass "release OS_ARCH is $rel_arch" ;;
      "") warn "release OS_ARCH absent" ;;
      *) fail "release OS_ARCH '$rel_arch' is not aarch64/arm64" ;;
    esac
  fi
else
  warn "no release file (version/vendor unverifiable from artifact)"
fi

# --- Modules ----------------------------------------------------------------------
if [ -e "$JRE/lib/modules" ]; then
  mod_size="$(stat -c %s "$JRE/lib/modules" 2>/dev/null || echo 0)"
  info "lib/modules present ($mod_size bytes)"
  count=""
  if [ -f "$JRE/lib/modules" ] && [ ! -s "$JRE/lib/modules" ]; then
    # Present-but-empty jimage is a broken/truncated artifact, not a
    # soft unknown: the JVM cannot boot without its module image.
    fail "lib/modules is an empty file (truncated jimage; JVM cannot boot)"
    count="skipped-empty"
  fi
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

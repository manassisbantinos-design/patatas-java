#!/usr/bin/env bash
# Strip a built Android ARM64 JRE image to a server-only runtime.
#
# Usage:
#   strip-runtime.sh [--dry-run] [--aggressive] [--keep-keytool]
#                    [--no-jfr] [--strip-elf] <jre-dir>
#   strip-runtime.sh --apply [same options] <jre-dir>
#
# Dry-run is the DEFAULT: nothing is deleted unless --apply is given.
# Every candidate path is printed with its size and a running total.
#
# Honest limits:
#   * Deletes launcher tools, headers, docs, debug info and (with
#     --aggressive) desktop/sound/debug native libraries from an already
#     built modular image. This saves download/storage size.
#   * It does NOT remove Java modules: classes live in lib/modules, so
#     deleting a .so only breaks code paths that load that library.
#     Real module removal is a build-time jlink decision (see
#     patches/README.md, patch 0006), not something this script fakes.
#   * Never touches: bin/java, lib/modules, lib/server/libjvm.so,
#     lib/classlist + lib/server/classes.jsa (CDS), conf/,
#     lib/security/ (cacerts = TLS to Mojang/plugin hosts),
#     lib/tzdb.dat, legal/ (GPL notices must ship), release.
#   * Headless AWT/ImageIO natives are KEPT by default: plugins render
#     maps/images with BufferedImage. --aggressive removes them and
#     will break such plugins; use only after a phone test proves the
#     plugin set never touches java.awt/javax.imageio.
#
# --strip-elf runs "$LLVM_STRIP" --strip-debug on *.so (set LLVM_STRIP
# to the NDK llvm-strip; host strip may not handle aarch64).
# --strip-debug only: full symbol stripping breaks hs_err reports.
set -euo pipefail

APPLY=0
AGGRESSIVE=0
KEEP_KEYTOOL=0
KEEP_JFR=1
STRIP_ELF=0
JRE=""

usage() {
  sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) APPLY=0 ;;
    --apply) APPLY=1 ;;
    --aggressive) AGGRESSIVE=1 ;;
    --keep-keytool) KEEP_KEYTOOL=1 ;;
    --keep-jfr) KEEP_JFR=1 ;;
    --no-jfr) KEEP_JFR=0 ;;
    --strip-elf) STRIP_ELF=1 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    *)
      if [ -n "$JRE" ]; then echo "extra argument: $1" >&2; exit 2; fi
      JRE="$1"
      ;;
  esac
  shift
done
if [ $# -gt 0 ]; then
  if [ -n "$JRE" ] || [ $# -gt 1 ]; then
    echo "extra arguments: $*" >&2; exit 2
  fi
  JRE="$1"
fi
[ -n "$JRE" ] || { usage >&2; exit 2; }

# --- Safety gates -----------------------------------------------------------
[ -d "$JRE" ] || { echo "not a directory: $JRE" >&2; exit 1; }
JRE_ABS="$(cd -P "$JRE" && pwd)"
case "$JRE_ABS" in
  /|/usr|/usr/*|/etc|/etc/*|/bin|/sbin|/lib|/lib/*|"$HOME")
    echo "refusing to strip system/home path: $JRE_ABS" >&2; exit 1 ;;
esac
for required in bin/java lib/modules lib/server/libjvm.so; do
  if [ ! -e "$JRE_ABS/$required" ]; then
    echo "not a modular JRE image (missing $required): $JRE_ABS" >&2
    exit 1
  fi
done
if [ "$STRIP_ELF" -eq 1 ] && [ "$APPLY" -eq 1 ]; then
  if [ -z "${LLVM_STRIP:-}" ] || [ ! -x "${LLVM_STRIP:-/nonexistent}" ]; then
    echo "--strip-elf --apply needs LLVM_STRIP=<NDK llvm-strip path>" >&2
    exit 1
  fi
fi

# --- Strip lists (relative to JRE root; missing entries are fine) ----------
REMOVE_TOOLS=(
  bin/jar bin/jarsigner bin/javac bin/javadoc bin/javap bin/jcmd
  bin/jconsole bin/jdb bin/jdeprscan bin/jdeps bin/jhsdb bin/jimage
  bin/jinfo bin/jlink bin/jmap bin/jmod bin/jpackage bin/jps
  bin/jrunscript bin/jshell bin/jstack bin/jstat bin/jstatd
  bin/rmiregistry bin/serialver
)
REMOVE_TREES=(
  include man demo sample lib/src.zip lib/ct.sym
)
REMOVE_GLOBS=( '*.diz' '*.debuginfo' '*.map' )
# Only with --aggressive; each group is a known breakage risk.
REMOVE_AGGRESSIVE=(
  # Desktop/sound: breaks java.awt, ImageIO, javax.sound, fonts.
  lib/libawt.so lib/libawt_headless.so lib/libawt_xawt.so lib/libjawt.so
  lib/libfontmanager.so lib/libfreetype.so lib/libjavajpeg.so
  lib/liblcms.so lib/libmlib_image.so lib/libsplashscreen.so
  lib/libjsound.so lib/libjsoundalsa.so lib/libprefs.so
  lib/fonts
  # Debug/attach: breaks JDWP and jcmd/jstack attach.
  lib/libdt_socket.so lib/libsaproc.so lib/libattach.so
  # JMX-remote/RMI/SCTP/PKCS11. libmanagement.so is kept on purpose
  # (local MXBeans; spark and similar plugins read them).
  lib/libmanagement_agent.so lib/libmanagement_ext.so lib/librmi.so
  lib/libsctp.so lib/libj2pkcs11.so
)

if [ "$KEEP_KEYTOOL" -eq 0 ]; then
  # Only needed for custom truststores on-device; cacerts stays.
  REMOVE_TOOLS+=(bin/keytool)
fi
if [ "$KEEP_JFR" -eq 0 ]; then
  REMOVE_TOOLS+=(bin/jfr)
  REMOVE_TREES+=(lib/jfr)
fi

TOTAL_KIB=0
COUNT=0

size_kib() {
  du -sk "$1" 2>/dev/null | awk '{print $1}'
}

report_and_maybe_remove() {
  local rel="$1" path="$JRE_ABS/$1" kib verb
  if [ "$APPLY" -eq 1 ]; then verb=REMOVE; else verb=WOULD; fi
  # Unlink symlinks themselves; never follow them out of the image.
  if [ -L "$path" ]; then
    echo "$verb LINK $rel -> $(readlink "$path")"
    if [ "$APPLY" -eq 1 ]; then rm -f "$path"; fi
    COUNT=$((COUNT + 1))
    return
  fi
  [ -e "$path" ] || return 0
  kib="$(size_kib "$path")"
  kib="${kib:-0}"
  TOTAL_KIB=$((TOTAL_KIB + kib))
  COUNT=$((COUNT + 1))
  printf '%s %8s KiB  %s\n' "$verb" "$kib" "$rel"
  if [ "$APPLY" -eq 1 ]; then rm -rf "$path"; fi
}

if [ "$APPLY" -eq 1 ]; then
  echo "APPLY mode: deleting from $JRE_ABS (aggressive=$AGGRESSIVE)"
else
  echo "DRY RUN: nothing will be deleted (pass --apply to delete)"
  echo "Target: $JRE_ABS (aggressive=$AGGRESSIVE)"
fi
echo "Before: $(du -sh "$JRE_ABS" 2>/dev/null | awk '{print $1}')"

for rel in "${REMOVE_TOOLS[@]}" "${REMOVE_TREES[@]}"; do
  report_and_maybe_remove "$rel"
done
if [ "$AGGRESSIVE" -eq 1 ]; then
  for rel in "${REMOVE_AGGRESSIVE[@]}"; do
    report_and_maybe_remove "$rel"
  done
fi
for pattern in "${REMOVE_GLOBS[@]}"; do
  while IFS= read -r -d '' found; do
    report_and_maybe_remove "${found#"$JRE_ABS"/}"
  done < <(find "$JRE_ABS" -name "$pattern" -print0 2>/dev/null)
done

if [ "$STRIP_ELF" -eq 1 ]; then
  echo "ELF: --strip-debug on *.so via ${LLVM_STRIP:-<LLVM_STRIP unset>}"
  while IFS= read -r -d '' so; do
    if [ "$APPLY" -eq 1 ]; then
      echo "STRIP ${so#"$JRE_ABS"/}"
      "$LLVM_STRIP" --strip-debug "$so"
    else
      echo "WOULD-STRIP ${so#"$JRE_ABS"/}"
    fi
  done < <(find "$JRE_ABS" -name '*.so' -print0 2>/dev/null)
fi

echo "Candidates: $COUNT path(s), ~$TOTAL_KIB KiB reclaimable"
if [ "$APPLY" -eq 1 ]; then
  echo "After:  $(du -sh "$JRE_ABS" 2>/dev/null | awk '{print $1}')"
  fail=0
  for required in bin/java lib/modules lib/server/libjvm.so \
                  lib/security/cacerts legal; do
    if [ -e "$JRE_ABS/$required" ]; then
      echo "OK still present: $required"
    else
      echo "MISSING after strip: $required" >&2; fail=1
    fi
  done
  [ -e "$JRE_ABS/lib/libc++_shared.so" ] \
    || echo "WARN no lib/libc++_shared.so (app must bundle it; see verify.sh)"
  exit "$fail"
else
  echo "Re-run with --apply to delete exactly the paths above."
fi

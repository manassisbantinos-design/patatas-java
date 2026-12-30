#!/usr/bin/env bash
# Self-test for verify-jre-artifact.sh --arch arm32 (armeabi-v7a)
# with a fake ELF32 ARM JRE tree: minimal ELF headers (machine
# ARM, class ELF32, PT_INTERP /system/bin/linker) crafted in
# python3 -- no real arm32 binary needed, nothing is executed.
# Positive: arm32 mode passes. Negatives: same tree in default
# aarch64 mode fails; arm32 tree naming linker64 fails; an
# AArch64 ELF64 lib in the tree fails the whole-tree scan.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
check() { if [ "$2" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS $1";
  else FAIL=$((FAIL+1)); echo "FAIL $1"; fi; }

# mkelf <path> <interp>: ELF32 LE, ET_DYN, EM_ARM(40), one
# PT_INTERP program header pointing at <interp> (empty = none,
# still a parseable header for .so fixtures).
mkelf() {
  python3 - "$1" "$2" <<'PYEOF'
import struct, sys
path, interp = sys.argv[1], sys.argv[2].encode() + b"\0"
ehsize, phsize = 52, 32
phoff = ehsize
interp_off = phoff + phsize
ident = b"\x7fELF" + bytes([1, 1, 1, 0]) + b"\0" * 8  # ELF32 LE
eh = struct.pack("<16sHHIIIIIHHHHHH", ident, 3, 40, 1, 0, phoff, 0,
                 0x05000000, ehsize, phsize, 1, 0, 0, 0)  # EF_ARM_EABI5
ph = struct.pack("<IIIIIIII", 3, interp_off, 0, 0,
                 len(interp), len(interp), 4, 1)  # PT_INTERP
with open(path, "wb") as f:
    f.write(eh + ph + interp)
PYEOF
}
# AArch64 ELF64 header fixture for the mixed-arch negative.
mkelf64() {
  python3 - "$1" <<'PYEOF'
import struct, sys
ident = b"\x7fELF" + bytes([2, 1, 1, 0]) + b"\0" * 8  # ELF64 LE
eh = struct.pack("<16sHHIQQQIHHHHHH", ident, 3, 183, 1, 0, 0, 0,
                 0, 64, 0, 0, 0, 0, 0)  # EM_AARCH64
open(sys.argv[1], "wb").write(eh)
PYEOF
}

mktree() { # <dir> <interp>
  mkdir -p "$1/bin" "$1/lib/server"
  mkelf "$1/bin/java" "$2"; chmod +x "$1/bin/java"
  mkelf "$1/lib/server/libjvm.so" ""
  mkelf "$1/lib/libjava.so" ""
  mkelf "$1/lib/libjli.so" ""
  mkelf "$1/lib/libnet.so" ""
  printf 'JAVA_VERSION="25.0.1"\nOS_ARCH="arm"\nMODULES="java.base"\n' \
    > "$1/release"
  printf 'fake-jimage' > "$1/lib/modules"
}

mktree "$TMP/arm32" /system/bin/linker
out="$(bash "$ROOT/scripts/verify-jre-artifact.sh" --arch arm32 "$TMP/arm32" 2>&1)"; rc=$?
printf '%s\n' "$out" | grep -E '^(PASS|FAIL|RESULT)' | head -20
[ $rc -eq 0 ] && printf '%s' "$out" | grep -q 'interpreter is Android bionic /system/bin/linker$'
check "fake ELF32 ARM tree passes --arch arm32 (linker, not linker64)" $?

out="$(bash "$ROOT/scripts/verify-jre-artifact.sh" "$TMP/arm32" 2>&1)"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "expected AArch64/ELF64"
check "same tree fails default aarch64 mode" $?

mktree "$TMP/badinterp" /system/bin/linker64
out="$(bash "$ROOT/scripts/verify-jre-artifact.sh" --arch arm32 "$TMP/badinterp" 2>&1)"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q '64-bit linker'
check "arm32 tree naming linker64 fails" $?

mktree "$TMP/mixed" /system/bin/linker
mkelf64 "$TMP/mixed/lib/libnet.so"
out="$(bash "$ROOT/scripts/verify-jre-artifact.sh" --arch arm32 "$TMP/mixed" 2>&1)"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q 'lib/libnet.so ELF is'
check "AArch64 .so in arm32 tree fails whole-tree scan" $?

out="$(bash "$ROOT/scripts/verify-jre-artifact.sh" --arch bogus "$TMP/arm32" 2>&1)"; rc=$?
[ $rc -eq 2 ]
check "unknown --arch rejected (exit 2)" $?

echo "RESULT $([ $FAIL -eq 0 ] && echo PASS || echo FAIL) (pass=$PASS fail=$FAIL)"
[ $FAIL -eq 0 ]

#!/usr/bin/env bash
# Fixture tests for the tar-entry guard in verify-jre-artifact.sh
# auto-extract mode: ../ entry, escaping symlink target and device
# entry are rejected before extraction; a clean tree is not.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
check() { if [ "$2" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS $1";
  else FAIL=$((FAIL+1)); echo "FAIL $1"; fi; }
mk() { # <dir> <python-tarfile-body>
  mkdir -p "$1"
  python3 - "$1/jre25-test.tar.xz" <<PYEOF
import tarfile, io, sys
tf = tarfile.open(sys.argv[1], "w:xz")
$2
tf.close()
PYEOF
}
run() { (cd "$1" && bash "$ROOT/scripts/verify-jre-artifact.sh" 2>&1); }
# ../ entry
mk "$TMP/a" 'i=tarfile.TarInfo("../evil"); d=b"x"; i.size=len(d); tf.addfile(i, io.BytesIO(d))'
out="$(run "$TMP/a")"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "unsafe tar entry" && [ ! -e "$TMP/evil" ]
check "../ entry rejected, nothing extracted outside" $?
# escaping symlink target
mk "$TMP/b" 'i=tarfile.TarInfo("lib/evil"); i.type=tarfile.SYMTYPE; i.linkname="../../etc"; tf.addfile(i)'
out="$(run "$TMP/b")"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "unsafe tar entry"
check "escaping symlink target rejected" $?
# device entry
mk "$TMP/c" 'i=tarfile.TarInfo("dev/null2"); i.type=tarfile.CHRTYPE; i.devmajor=1; i.devminor=3; tf.addfile(i)'
out="$(run "$TMP/c")"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "unsafe tar entry"
check "device entry rejected" $?
# clean tree: guard passes (later arch checks may FAIL on fake java,
# but never with the unsafe-tar message); relative symlink allowed
mk "$TMP/d" 'i=tarfile.TarInfo("bin/java"); d=b"fake"; i.size=len(d); i.mode=0o755; tf.addfile(i, io.BytesIO(d))
i=tarfile.TarInfo("lib/libjava.so"); i.type=tarfile.SYMTYPE; i.linkname="libjava.so.1"; tf.addfile(i)'
out="$(run "$TMP/d")"
! printf '%s' "$out" | grep -q "unsafe tar entry"
check "clean tree + relative symlink not rejected by tar guard" $?
# legit JRE-style climbing symlink that stays inside must pass guard
mk "$TMP/e" 'i=tarfile.TarInfo("bin/java"); d=b"fake"; i.size=len(d); i.mode=0o755; tf.addfile(i, io.BytesIO(d))
i=tarfile.TarInfo("lib/server/libjvm.so"); i.type=tarfile.SYMTYPE; i.linkname="../libjvm.so"; tf.addfile(i)'
out="$(run "$TMP/e")"
! printf '%s' "$out" | grep -q "unsafe tar entry"
check "climbing symlink staying inside tree allowed" $?
# escaping hardlink target (resolved from archive root, not entry dir)
mk "$TMP/f" 'i=tarfile.TarInfo("lib/evil"); i.type=tarfile.LNKTYPE; i.linkname="../../etc/passwd"; tf.addfile(i)'
out="$(run "$TMP/f")"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "unsafe tar"
check "escaping hardlink target rejected" $?
# absolute symlink target
mk "$TMP/g" 'i=tarfile.TarInfo("lib/evil"); i.type=tarfile.SYMTYPE; i.linkname="/etc/passwd"; tf.addfile(i)'
out="$(run "$TMP/g")"; rc=$?
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "unsafe tar"
check "absolute symlink target rejected" $?
echo "test-verify-tar: $PASS/$((PASS+FAIL)) PASS"
[ "$FAIL" -eq 0 ]

#!/usr/bin/env bash
# Fixture tests for scripts/package.sh: deterministic tar hash,
# version path-traversal reject, non-JRE tree reject.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
check() { # <name> <0|1>
  if [ "$2" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS $1";
  else FAIL=$((FAIL+1)); echo "FAIL $1"; fi
}
mkdir -p "$TMP/jre/bin" "$TMP/jre/lib" "$TMP/work"
echo fake > "$TMP/jre/bin/java"; chmod +x "$TMP/jre/bin/java"
echo x > "$TMP/jre/lib/a.so"
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/jre" 0.1.0 >/dev/null 2>&1)
H1="$(cut -d' ' -f1 "$TMP"/work/out/*.sha256 2>/dev/null)"
touch -d '2030-01-01' "$TMP/jre/bin/java" "$TMP/jre/lib/a.so"
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/jre" 0.1.0 >/dev/null 2>&1)
H2="$(cut -d' ' -f1 "$TMP"/work/out/*.sha256 2>/dev/null)"
[ -n "$H1" ] && [ "$H1" = "$H2" ]; check "deterministic hash across mtime change" $?
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/jre" '../evil' >/dev/null 2>&1)
[ $? -ne 0 ] && [ ! -e "$TMP/evil-android-arm64.tar.xz" ]
check "version ../ traversal rejected, nothing written outside out/" $?
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/jre" '.hidden' >/dev/null 2>&1)
[ $? -ne 0 ]; check "leading-dot version rejected" $?
mkdir -p "$TMP/empty"
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/empty" 0.1.0 >/dev/null 2>&1)
[ $? -ne 0 ]; check "tree without bin/java rejected" $?
(cd "$TMP/work" && bash "$ROOT/scripts/package.sh" "$TMP/nope" 0.1.0 >/dev/null 2>&1)
[ $? -ne 0 ]; check "missing dir rejected" $?
ls "$TMP"/work/out/*.part.* >/dev/null 2>&1; [ $? -ne 0 ]
check "no .part left after successful package" $?
(cd "$TMP/work/out" && sha256sum -c ./*.sha256 >/dev/null 2>&1)
check "sha256 file verifies against final artifact name" $?
echo "test-package: $PASS/$((PASS+FAIL)) PASS"
[ "$FAIL" -eq 0 ]

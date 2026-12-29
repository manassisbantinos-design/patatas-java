#!/usr/bin/env bash
# Tests for gc-flags.sh with a fake java stub (no real JDK needed).
# Stub behaviour via env: STUB_REJECT=<substring> fails any run whose
# argv contains it; STUB_CONFLICT_A/B fail only when both appear
# (solo probes pass, combined preset fails).
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/java" <<'STUB'
#!/usr/bin/env bash
args=" $* "
if [ -n "${STUB_REJECT:-}" ]; then
  case "$args" in *"$STUB_REJECT"*)
    echo "Unrecognized VM option '$STUB_REJECT'" >&2; exit 1;; esac
fi
if [ -n "${STUB_CONFLICT_A:-}" ] && [ -n "${STUB_CONFLICT_B:-}" ]; then
  case "$args" in *"$STUB_CONFLICT_A"*)
    case "$args" in *"$STUB_CONFLICT_B"*)
      echo "conflicting flags" >&2; exit 1;; esac;; esac
fi
echo 'openjdk version "25.0.1" 2025-10-21' >&2
exit 0
STUB
chmod +x "$TMP/java"
pass=0; fail=0
check() { # label condition...
  local label="$1"; shift
  if "$@"; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: $label" >&2; fi
}

# Clean build: full g1 preset emitted.
out="$(bash "$DIR/gc-flags.sh" --java "$TMP/java" --preset g1 2>/dev/null)"
check "clean emits UseG1GC" grep -q "UseG1GC" <<<"$out"
check "clean emits dedup" grep -q "UseStringDeduplication" <<<"$out"
check "clean emits ExitOnOOM" grep -q "ExitOnOutOfMemoryError" <<<"$out"
check "clean emits UTF-8 encoding" grep -q "file.encoding=UTF-8" <<<"$out"
check "clean emits cached-buffer cap" grep -q "maxCachedBufferSize=262144" <<<"$out"
check "clean emits NMT off" grep -q "NativeMemoryTracking=off" <<<"$out"
check "clean emits code-cache cap" grep -q "ReservedCodeCacheSize=128m" <<<"$out"
check "clean emits parallel ref proc" grep -q "ParallelRefProcEnabled" <<<"$out"
check "clean emits cond card mark" grep -q "UseCondCardMark" <<<"$out"
check "no heap dump flag" bash -c "! grep -q HeapDump <<<\"$out\""

# Optional flag rejected solo: preset still emitted without it.
out="$(STUB_REJECT=UseStringDeduplication \
  bash "$DIR/gc-flags.sh" --java "$TMP/java" --preset g1 2>/dev/null)"
check "solo-reject still emits G1" grep -q "UseG1GC" <<<"$out"
check "solo-reject drops dedup" bash -c "! grep -q UseStringDeduplication <<<\"$out\""

# Combined-only conflict (pause + dedup): greedy drop must emit a
# starting preset keeping the required flag, not fail outright.
out="$(STUB_CONFLICT_A=MaxGCPauseMillis STUB_CONFLICT_B=UseStringDeduplication \
  bash "$DIR/gc-flags.sh" --java "$TMP/java" --preset g1 2>/dev/null)"
rc=$?
check "combined conflict rc=0" test "$rc" -eq 0
check "combined conflict keeps G1" grep -q "UseG1GC" <<<"$out"
check "combined conflict drops one side" bash -c \
  "! { grep -q MaxGCPauseMillis <<<\"$out\" && grep -q UseStringDeduplication <<<\"$out\"; }"

# Required flag rejected: fail, emit nothing on stdout.
out="$(STUB_REJECT=UseG1GC \
  bash "$DIR/gc-flags.sh" --java "$TMP/java" --preset g1 2>/dev/null)"
rc=$?
check "required rejected rc!=0" test "$rc" -ne 0
check "required rejected emits nothing" test -z "$out"

# Bounded GC log rotation emitted; unsafe path rejected (injection).
out="$(bash "$DIR/gc-flags.sh" --java "$TMP/java" --preset g1 --gc-log /tmp/gc.log 2>/dev/null)"
check "gc-log rotation" grep -q "filecount=3,filesize=5M" <<<"$out"
bash "$DIR/gc-flags.sh" --java "$TMP/java" --gc-log '/tmp/gc.log:filecount=0' >/dev/null 2>&1
check "gc-log unsafe path rejected" test "$?" -ne 0

echo "gc-flags tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

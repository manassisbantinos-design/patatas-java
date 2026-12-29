#!/usr/bin/env bash
# Validate GC/JVM tuning flags against a real java binary and print
# only the preset flags that actually start on that build.
#
# Usage:
#   gc-flags.sh --java <path-to-java> [--preset g1|g1-compact|zgc]
#               [--pause-ms 50|100|200] [--gc-log <path>] [--check-only]
#
# Why: a flag that is real on one JDK build can be unrecognized,
# deprecated or experimental-gated on another (e.g. compact object
# headers, UseCompressedClassPointers deprecation in 25). Shipping
# an unrecognized -XX flag aborts JVM startup, so presets are
# probed flag-by-flag with `java <flag> -version` and only passing
# flags are emitted. Rejected flags are reported on stderr.
#
# Honest limits:
#   * This validates that flags START, not that they help. Gain is
#     decided by the A/B protocol in docs/GC-TUNING.md on the
#     target phone (MSPT p95 / idle RSS), never by this script.
#   * Run it on the shipped Android ARM64 runtime before baking a
#     preset into defaults; a desktop x86_64 pass proves nothing
#     about the phone build.
#   * -XX:+UseNeon is deliberately absent: HotSpot has no such
#     option (verified: "Unrecognized VM option"), ASIMD is
#     runtime-detected on ARMv8.
set -euo pipefail

JAVA=""
PRESET="g1"
PAUSE_MS="100"
CHECK_ONLY=0
GC_LOG=""

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --java) JAVA="${2:?--java needs a path}"; shift 2 ;;
    --preset) PRESET="${2:?--preset needs a name}"; shift 2 ;;
    --pause-ms) PAUSE_MS="${2:?--pause-ms needs ms}"; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    --gc-log) GC_LOG="${2:?--gc-log needs a path}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$JAVA" ] || { echo "--java is required" >&2; usage >&2; exit 2; }
[ -x "$JAVA" ] || { echo "java not executable: $JAVA" >&2; exit 1; }
case "$PAUSE_MS" in
  50|100|200) ;;
  *) echo "--pause-ms must be 50, 100 or 200 (A/B values)" >&2; exit 2 ;;
esac

# ExitOnOutOfMemoryError in every preset: a wedged OOM JVM that
# stays alive blocks restart and holds RAM; exiting lets the app
# surface the crash. Deliberately NO HeapDumpOnOutOfMemoryError:
# the dump is heap-sized and would fill phone storage.
# Candidate flags per preset. Order matters only for readability;
# heap sizing (-Xms/-Xmx) is the app's choice and not emitted here.
# REQUIRED is the preset-defining flag: if this build rejects it,
# fail instead of silently emitting a different preset under this
# name (e.g. g1-compact on Java 21, where compact object headers
# do not exist, would otherwise run as plain g1 and poison an A/B;
# the app gates COH on javaVersion >= 25 for the same reason).
# Non-defining rejections stay non-fatal notes.
# NativeMemoryTracking=off explicit: diagnostic overhead must not
# sneak in via JAVA_TOOL_OPTIONS on the phone (later flag wins).
# ReservedCodeCacheSize=128m in every preset: HotSpot default
# reserves 240m native for JIT code; 128m is ample for a Paper
# server and caps native RAM on a 4GB phone (A/B gate: if JIT
# compilation stops, raise it). Probed like every candidate.
# ParallelRefProcEnabled explicit in G1 presets: default-on in
# HotSpot, but a stray JAVA_TOOL_OPTIONS -XX:-ParallelRefProcEnabled
# would silently serialise reference processing (later flag wins).
# UseCondCardMark in G1 presets (same as app launch flags):
# conditional card marking cuts G1 card-table work on larger heaps.
# -Djdk.nio.maxCachedBufferSize=262144 in every preset (same as
# the app launch flags): caps per-thread cached direct buffers
# (Netty/file IO) so they cannot quietly hold phone RAM.
case "$PRESET" in
  g1)
    REQUIRED="-XX:+UseG1GC"
    CANDIDATES=(
      "-XX:+UseG1GC"
      "-XX:MaxGCPauseMillis=$PAUSE_MS"
      "-XX:+UseStringDeduplication"
      "-XX:+ParallelRefProcEnabled"
      "-XX:+UseCondCardMark"
      "-XX:G1PeriodicGCInterval=120000"
      "-XX:+ExitOnOutOfMemoryError"
      "-Djava.awt.headless=true"
      "-Dfile.encoding=UTF-8"
      "-Djdk.nio.maxCachedBufferSize=262144"
      "-XX:NativeMemoryTracking=off"
      "-XX:ReservedCodeCacheSize=128m"
    ) ;;
  g1-compact)
    REQUIRED="-XX:+UseCompactObjectHeaders"
    CANDIDATES=(
      "-XX:+UseG1GC"
      "-XX:MaxGCPauseMillis=$PAUSE_MS"
      "-XX:+UseStringDeduplication"
      "-XX:+ParallelRefProcEnabled"
      "-XX:+UseCondCardMark"
      "-XX:G1PeriodicGCInterval=120000"
      "-XX:+UseCompactObjectHeaders"
      "-XX:+ExitOnOutOfMemoryError"
      "-Djava.awt.headless=true"
      "-Dfile.encoding=UTF-8"
      "-Djdk.nio.maxCachedBufferSize=262144"
      "-XX:NativeMemoryTracking=off"
      "-XX:ReservedCodeCacheSize=128m"
    ) ;;
  zgc)
    # A/B only: higher CPU/RAM overhead, likely loses to G1 on a
    # 4 GB phone. Included so the comparison is one command away.
    REQUIRED="-XX:+UseZGC"
    CANDIDATES=(
      "-XX:+UseZGC"
      "-XX:+ExitOnOutOfMemoryError"
      "-Djava.awt.headless=true"
      "-Dfile.encoding=UTF-8"
      "-Djdk.nio.maxCachedBufferSize=262144"
      "-XX:NativeMemoryTracking=off"
      "-XX:ReservedCodeCacheSize=128m"
    ) ;;
  *)
    echo "unknown preset: $PRESET (g1|g1-compact|zgc)" >&2; exit 2 ;;
esac

# Optional bounded GC log: rotation caps phone storage use
# (3 files x 5M); unbounded -Xlog filled storage on long runs.
# Path must be a plain token: colon/comma/space would inject
# extra -Xlog options, so reject instead of escaping.
if [ -n "$GC_LOG" ]; then
  case "$GC_LOG" in
    *[!A-Za-z0-9/._-]*)
      echo "--gc-log path has unsafe characters: $GC_LOG" >&2; exit 2 ;;
  esac
  CANDIDATES+=("-Xlog:gc:file=$GC_LOG:time,uptime:filecount=3,filesize=5M")
fi

echo "java: $JAVA" >&2
VERSION_OUT="$("$JAVA" -version 2>&1)" || {
  echo "java -version failed: $JAVA" >&2; exit 1; }
printf '%s\n' "$VERSION_OUT" | head -1 >&2
case "$VERSION_OUT" in
  *[Vv]ersion*|*OpenJDK*|*Temurin*) ;;
  *) echo "not a java binary (no version banner): $JAVA" >&2; exit 1 ;;
esac
echo "preset: $PRESET (pause-ms=$PAUSE_MS)" >&2

ACCEPTED=()
REJECTED=0
REQUIRED_OK=0
for flag in "${CANDIDATES[@]}"; do
  out="$("$JAVA" "$flag" -version 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -eq 0 ]; then
    if [ "$flag" = "$REQUIRED" ]; then REQUIRED_OK=1; fi
    ACCEPTED+=("$flag")
    echo "OK      $flag" >&2
    # Surface deprecation warnings instead of hiding them.
    printf '%s\n' "$out" | grep -i 'warning' >&2 || true
  else
    REJECTED=$((REJECTED + 1))
    echo "REJECT  $flag" >&2
    printf '%s\n' "$out" | head -2 >&2
  fi
done

# The whole accepted set must also start together (flag conflicts
# only show up in combination, e.g. two collectors at once). On a
# combined failure drop optional flags last-first (least important
# tuning goes first) and re-probe, instead of emitting nothing:
# a preset that starts with one tuning flag missing beats no
# preset. The REQUIRED flag is never dropped; if it alone (with
# whatever cannot be dropped) still fails, that is a real FAIL.
while [ "${#ACCEPTED[@]}" -gt 0 ]; do
  if "$JAVA" "${ACCEPTED[@]}" -version >/dev/null 2>&1; then
    echo "OK      combined preset starts" >&2
    break
  fi
  drop=-1
  for ((i = ${#ACCEPTED[@]} - 1; i >= 0; i--)); do
    if [ "${ACCEPTED[i]}" != "$REQUIRED" ]; then drop=$i; break; fi
  done
  if [ "$drop" -lt 0 ]; then
    echo "FAIL    combined preset does not start" >&2
    exit 1
  fi
  echo "DROP    ${ACCEPTED[drop]} (combined preset conflict)" >&2
  unset 'ACCEPTED[drop]'
  ACCEPTED=("${ACCEPTED[@]}")
  REJECTED=$((REJECTED + 1))
done

if [ "$REQUIRED_OK" -ne 1 ]; then
  echo "FAIL    preset $PRESET unavailable on this build ($REQUIRED rejected); emitting nothing" >&2
  exit 1
fi

if [ "$CHECK_ONLY" -eq 0 ]; then
  # Single line, space-separated: safe to paste into app launch args
  # or pass after `--` to scripts/benchmark-jre.sh (word-splitting
  # is the caller's explicit choice there).
  printf '%s\n' "${ACCEPTED[*]}"
fi

# Rejected candidates are information, not failure: the emitted
# preset is still safe to start. Exit non-zero only above.
[ "$REJECTED" -eq 0 ] || echo "note: $REJECTED candidate(s) rejected on this build" >&2
exit 0

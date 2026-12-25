#!/usr/bin/env bash
# Benchmark a JRE running a Leaf/Paper server jar: boot, RSS, TPS.
#
# Usage:
#   benchmark-jre.sh --dry-run
#   benchmark-jre.sh --java <path-to-java> --jar <server.jar> \
#       [--workdir <dir>] [--runs N] [--xmx 1536M] [--timeout 600] \
#       [--settle 30] [--csv <file>] [--label <name>] \
#       [-- <extra JVM args...>]
#
# What is measured, per run (fresh copy semantics are the caller's job:
# point --workdir at a throwaway copy of the world, never the live one):
#   boot_s      wall time from process start to the server's "Done ("
#               line in its log (also records the Done seconds the
#               server itself prints, as done_s)
#   rss_peak_kb peak VmRSS sampled from /proc/<pid>/status every 0.5s
#               (Linux/Android only; "n/a" elsewhere, never invented)
#   rss_idle_kb VmRSS after Done + --settle seconds idle
#   tps_raw     raw console lines answering the `tps` command. Leaf/
#               Paper TPS formatting varies by version, so the raw
#               line is recorded verbatim; if nothing matches, the
#               field is "unparsed" and the log path is printed.
#               This script never fabricates a TPS number.
# Then it sends `stop`, waits for clean exit, and kills on timeout.
#
# Honest placeholders / not wired yet:
#   * Phone runs: there is no adb/app harness here yet. On the phone
#     today the same numbers come from the PatatasMC app log + system
#     RAM readout (docs/BENCHMARK.md baseline). TODO(phone-harness):
#     drive this script inside Termux/app sandbox once a shell route
#     exists, or parse exported app logs with the same field names.
#   * MSPT/spark, chunk-load and player-join load tests are manual
#     (docs/BENCHMARK.md matrix); this script covers boot/RSS/TPS only.
#   * CDS cold vs warm: run with a fresh --workdir for cold; the
#     script does not delete CDS archives itself.
set -euo pipefail

JAVA=""
JAR=""
WORKDIR=""
RUNS=1
XMX="1536M"
TIMEOUT=600
SETTLE=30
CSV=""
LABEL="unlabeled"
DRY_RUN=0
EXTRA_JVM_ARGS=()

usage() {
  sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --java) JAVA="${2:?--java needs a path}"; shift 2 ;;
    --jar) JAR="${2:?--jar needs a path}"; shift 2 ;;
    --workdir) WORKDIR="${2:?--workdir needs a dir}"; shift 2 ;;
    --runs) RUNS="${2:?--runs needs N}"; shift 2 ;;
    --xmx) XMX="${2:?--xmx needs a size}"; shift 2 ;;
    --timeout) TIMEOUT="${2:?--timeout needs seconds}"; shift 2 ;;
    --settle) SETTLE="${2:?--settle needs seconds}"; shift 2 ;;
    --csv) CSV="${2:?--csv needs a file}"; shift 2 ;;
    --label) LABEL="${2:?--label needs a name}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; EXTRA_JVM_ARGS=("$@"); break ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$RUNS$TIMEOUT$SETTLE" in
  *[!0-9]*) echo "--runs/--timeout/--settle must be integers" >&2; exit 2 ;;
esac

if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY RUN benchmark plan (nothing executed):"
  echo "  java:    ${JAVA:-<--java required for a real run>}"
  echo "  jar:     ${JAR:-<--jar required for a real run>}"
  echo "  workdir: ${WORKDIR:-<temp dir, caller supplies world copy>}"
  echo "  command: java -Xms$XMX -Xmx$XMX ${EXTRA_JVM_ARGS[*]:-} -jar <jar> nogui"
  echo "  runs=$RUNS timeout=${TIMEOUT}s settle=${SETTLE}s label=$LABEL"
  echo "  measures: boot_s (start->Done), done_s (server-printed),"
  echo "            rss_peak_kb + rss_idle_kb (/proc VmRSS), tps_raw"
  echo "            (raw 'tps' console reply, 'unparsed' if no match)"
  echo "  TODO(phone-harness): no adb/app driver yet; phone numbers"
  echo "  still come from PatatasMC app log (docs/BENCHMARK.md)."
  exit 0
fi

[ -n "$JAVA" ] || { echo "--java is required (or use --dry-run)" >&2; exit 2; }
[ -n "$JAR" ] || { echo "--jar is required (or use --dry-run)" >&2; exit 2; }
[ -x "$JAVA" ] || { echo "java not executable: $JAVA" >&2; exit 1; }
[ -f "$JAR" ] || { echo "jar not found: $JAR" >&2; exit 1; }
if [ -z "$WORKDIR" ]; then
  WORKDIR="$(mktemp -d)"
  echo "workdir: $WORKDIR (fresh; server will generate a new world)"
fi
mkdir -p "$WORKDIR"
# A benchmark server must not stop at the EULA prompt.
if [ ! -f "$WORKDIR/eula.txt" ]; then
  echo "eula=true" > "$WORKDIR/eula.txt"
  echo "wrote $WORKDIR/eula.txt (benchmark workdir only)"
fi

JAVA_VERSION="$("$JAVA" -version 2>&1 | head -1 || true)"
echo "java: $JAVA"
echo "version: ${JAVA_VERSION:-unknown}"
echo "jar: $JAR  label: $LABEL  xmx: $XMX"

now_s() { date +%s.%N 2>/dev/null || date +%s; }

rss_kb() {
  # VmRSS of $1 in KiB, or empty if unavailable (non-Linux / exited).
  awk '/^VmRSS:/ {print $2}' "/proc/$1/status" 2>/dev/null || true
}

run_once() {
  local run="$1" log fifo pid start end boot_s done_s peak idle tps_raw
  local deadline rss
  log="$WORKDIR/benchmark-run${run}.log"
  fifo="$WORKDIR/benchmark-run${run}.fifo"
  rm -f "$fifo"; mkfifo "$fifo"
  start="$(now_s)"
  (
    cd "$WORKDIR"
    exec "$JAVA" "-Xms$XMX" "-Xmx$XMX" "${EXTRA_JVM_ARGS[@]}" \
      -jar "$JAR" nogui < "$fifo" > "$log" 2>&1
  ) &
  pid=$!
  # Keep the FIFO open for writing so the server does not see EOF.
  exec 3>"$fifo"

  peak=0; boot_s=""; done_s=""
  deadline=$(( $(date +%s) + TIMEOUT ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    rss="$(rss_kb "$pid")"
    if [ -n "$rss" ] && [ "$rss" -gt "$peak" ]; then peak="$rss"; fi
    if grep -q 'Done (' "$log" 2>/dev/null; then
      end="$(now_s)"
      boot_s="$(awk -v a="$start" -v b="$end" 'BEGIN {printf "%.1f", b-a}')"
      done_s="$(grep -o 'Done ([0-9.]*s)' "$log" | head -1 \
        | sed 's/Done (//; s/s)//')"
      break
    fi
    sleep 0.5
  done

  if [ -z "$boot_s" ]; then
    echo "run $run: FAILED to reach Done within ${TIMEOUT}s (log: $log)" >&2
    echo "stop" >&3 || true
    sleep 2; kill "$pid" 2>/dev/null || true
    exec 3>&-; rm -f "$fifo"
    return 1
  fi
  echo "run $run: boot_s=$boot_s done_s=${done_s:-unparsed}"

  sleep "$SETTLE"
  idle="$(rss_kb "$pid")"
  rss="$(rss_kb "$pid")"
  if [ -n "$rss" ] && [ "$rss" -gt "$peak" ]; then peak="$rss"; fi
  echo "run $run: rss_peak_kb=${peak:-n/a} rss_idle_kb=${idle:-n/a}"

  echo "tps" >&3
  sleep 3
  tps_raw="$(grep -iE 'tps from last|current tps|tps:' "$log" | tail -1 || true)"
  if [ -z "$tps_raw" ]; then
    tps_raw="unparsed"
    echo "run $run: tps=unparsed (raw log: $log)"
  else
    echo "run $run: tps_raw=$tps_raw"
  fi

  echo "stop" >&3
  deadline=$(( $(date +%s) + 120 ))
  while kill -0 "$pid" 2>/dev/null && [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 0.5
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo "run $run: WARN server did not stop in 120s, killing" >&2
    kill "$pid" 2>/dev/null || true
  fi
  wait "$pid" 2>/dev/null || true
  exec 3>&-; rm -f "$fifo"

  if [ -n "$CSV" ]; then
    if [ ! -f "$CSV" ]; then
      echo "timestamp,label,run,boot_s,done_s,rss_peak_kb,rss_idle_kb,tps_raw,java_version" > "$CSV"
    fi
    # tps_raw may contain commas; quote it, doubling inner quotes.
    local tps_csv="${tps_raw//\"/\"\"}"
    printf '%s,%s,%s,%s,%s,%s,%s,"%s","%s"\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$LABEL" "$run" "$boot_s" \
      "${done_s:-}" "$peak" "${idle:-}" "$tps_csv" \
      "${JAVA_VERSION//\"/\"\"}" >> "$CSV"
    echo "run $run: appended to $CSV"
  fi
}

fail=0
run=1
while [ "$run" -le "$RUNS" ]; do
  run_once "$run" || fail=1
  run=$((run + 1))
done
exit "$fail"

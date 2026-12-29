#!/usr/bin/env bash
# GC A/B with a Minecraft-tick-shaped workload (not just smoke).
#
# Usage:
#   gc-ab.sh --java <java> [--presets baseline,serial,parallel,g1-50,g1-100,g1-200,g1-compact,zgc]
#            [--runs 3] [--seconds 8] [--xmx 256M|dynamic] [--out <dir>] [--keep]
#   gc-ab.sh --dry-run [same options]
#
# Why this exists (docs/GC-TUNING.md): ab-strip-gc.sh smoke timings
# are startup/allocation noise and cannot rank collectors. This
# script runs a tick loop shaped like a Leaf server tick:
#   * live set: ring of entity-like objects + chunk-section byte[]
#     held across ticks (old-gen pressure, ~40% of heap target)
#   * per tick: short-lived entity/packet objects, duplicate
#     strings (string-dedup candidate), section churn
#   * measures per-tick duration p50/p95/p99/max, ticks/sec,
#     GC pause count/total/max from -Xlog:gc, peak RSS
# Runs are INTERLEAVED (preset order rotates every round) so a
# neighbour process warming up mid-benchmark hits every preset,
# not just the last one. Medians of --runs; >=5% = win, else noise
# (same verdict rule as the rest of the project).
#
# Honest limits:
#   * Desktop x86_64 / loaded VM numbers prove NOTHING about the
#     Kirin 710 phone. This ranks flags on the machine it runs on;
#     the phone A/B in docs/BENCHMARK.md still decides defaults.
#   * If loadavg > cores the script prints UNRELIABLE and the
#     verdict must be ignored (correctness smoke only).
#   * Needs javac next to java (precompiles the workload once);
#     a stripped JRE without javac cannot run this — compile on a
#     full JDK, ship the .class, or use benchmark-jre.sh --jar.
#   * --xmx dynamic = all MemAvailable at invocation (max dynamic,
#     Manassis 2026-12-25; heap fixed once the JVM starts). On a
#     shared VM prefer an explicit small heap (default 256M).
set -euo pipefail

JAVA="" PRESETS="baseline,g1-100,g1-compact,zgc"
RUNS=3 SECONDS_RUN=8 XMX="256M" OUT="" KEEP=0 DRY_RUN=0

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --java) JAVA="${2:?--java needs a path}"; shift 2 ;;
    --presets) PRESETS="${2:?}"; shift 2 ;;
    --runs) RUNS="${2:?}"; shift 2 ;;
    --seconds) SECONDS_RUN="${2:?}"; shift 2 ;;
    --xmx) XMX="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$RUNS$SECONDS_RUN" in *[!0-9]*) echo "--runs/--seconds must be integers" >&2; exit 2 ;; esac
[ "$RUNS" -ge 1 ] && [ "$SECONDS_RUN" -ge 2 ] || { echo "--runs>=1, --seconds>=2" >&2; exit 2; }
IFS=',' read -ra PRESET_LIST <<< "$PRESETS"
for p in "${PRESET_LIST[@]}"; do
  case "$p" in baseline|serial|parallel|g1-50|g1-100|g1-200|g1-compact|zgc) ;;
    *) echo "unknown preset: $p" >&2; exit 2 ;; esac
done

if [ "$XMX" = "dynamic" ]; then
  AVAIL_MB="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || true)"
  [ -n "$AVAIL_MB" ] && [ "$AVAIL_MB" -gt 0 ] || { echo "--xmx dynamic needs /proc/meminfo" >&2; exit 1; }
  XMX="${AVAIL_MB}M"; echo "xmx dynamic -> $XMX (all MemAvailable now)"
fi

preset_flags() {
  case "$1" in
    baseline)   echo "" ;;
    serial)     echo "-XX:+UseSerialGC" ;;
    parallel)   echo "-XX:+UseParallelGC" ;;
    g1-50)      echo "-XX:+UseG1GC -XX:MaxGCPauseMillis=50 -XX:+UseStringDeduplication -XX:G1PeriodicGCInterval=120000" ;;
    g1-100)     echo "-XX:+UseG1GC -XX:MaxGCPauseMillis=100 -XX:+UseStringDeduplication -XX:G1PeriodicGCInterval=120000" ;;
    g1-200)     echo "-XX:+UseG1GC -XX:MaxGCPauseMillis=200 -XX:+UseStringDeduplication -XX:G1PeriodicGCInterval=120000" ;;
    g1-compact) echo "-XX:+UseG1GC -XX:MaxGCPauseMillis=100 -XX:+UseStringDeduplication -XX:G1PeriodicGCInterval=120000 -XX:+UseCompactObjectHeaders" ;;
    zgc)        echo "-XX:+UseZGC" ;;
  esac
}

if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY RUN GC A/B plan:"
  echo "  java: ${JAVA:-<required>}  presets: $PRESETS"
  echo "  runs: $RUNS interleaved x ${SECONDS_RUN}s, xmx=$XMX, >=5% = win"
  for p in "${PRESET_LIST[@]}"; do echo "  $p: $(preset_flags "$p")"; done
  exit 0
fi

[ -n "$JAVA" ] && [ -x "$JAVA" ] || { echo "--java <executable> required" >&2; exit 2; }
JAVA_ABS="$(cd -P "$(dirname "$JAVA")" && pwd)/$(basename "$JAVA")"
JAVAC="$(dirname "$JAVA_ABS")/javac"
[ -x "$JAVAC" ] || { echo "no javac next to java (stripped JRE?): compile TickSim on a full JDK first" >&2; exit 1; }
"$JAVA_ABS" -version 2>&1 | head -1

# Load gate: timing on an oversubscribed box is fiction.
CORES="$(nproc 2>/dev/null || echo 1)"
LOAD1="$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 0)"
UNRELIABLE="$(awk -v l="$LOAD1" -v c="$CORES" 'BEGIN{print (l>c)?1:0}')"
echo "load1=$LOAD1 cores=$CORES $([ "$UNRELIABLE" -eq 1 ] && echo 'UNRELIABLE timing (load>cores) — correctness smoke only' || echo 'load ok')"

OUT="${OUT:-$PWD/patatas-gc-ab-$(date +%Y%m%d%H%M%S)}"
mkdir -p "$OUT"
CSV="$OUT/gc-ab.csv"
echo "timestamp,preset,round,ticks,tps,tick_p50_ms,tick_p95_ms,tick_p99_ms,tick_max_ms,gc_pauses,gc_pause_total_ms,gc_pause_max_ms,rss_kb,rc" > "$CSV"
cleanup() { [ "$KEEP" -eq 1 ] || rm -rf "$OUT/work"; }
trap cleanup EXIT
mkdir -p "$OUT/work"

cat > "$OUT/work/TickSim.java" <<'JAVA'
import java.util.*;
// Leaf-tick-shaped GC workload: held live set + per-tick churn.
// Args: seconds. Prints key=value metrics; durations in ms.
public class TickSim {
  static final class Entity {
    double x, y, z; String name; byte[] data;
    Entity(int i) { x = i; y = i * 2; z = i * 3;
      name = new String("minecraft:entity-" + (i % 64)); // dup strings
      data = new byte[512]; }
  }
  public static void main(String[] a) {
    long seconds = Long.parseLong(a[0]);
    // Live set sized from heap: ~35% held across the whole run.
    long heap = Runtime.getRuntime().maxMemory();
    int liveCount = (int) Math.max(2000, heap / 4 / 700);
    Entity[] live = new Entity[liveCount];
    for (int i = 0; i < liveCount; i++) live[i] = new Entity(i);
    List<Long> tickNs = new ArrayList<>();
    long checksum = 0; int tick = 0;
    // Warmup 1s (JIT + first GCs) not measured. Deadline starts
    // AFTER warmup: setting it before would shrink the measured
    // window to seconds-1 while tps divides by seconds.
    long warmEnd = System.nanoTime() + 1_000_000_000L;
    while (System.nanoTime() < warmEnd) checksum += doTick(live, tick++);
    tick = 0;
    long deadline = System.nanoTime() + seconds * 1_000_000_000L;
    while (System.nanoTime() < deadline) {
      long t0 = System.nanoTime();
      checksum += doTick(live, tick++);
      tickNs.add(System.nanoTime() - t0);
    }
    Collections.sort(tickNs);
    int n = tickNs.size();
    System.out.println("ticks=" + n);
    System.out.printf("tps=%.1f%n", n / (double) seconds);
    System.out.printf("tick_p50_ms=%.3f%n", pct(tickNs, 50));
    System.out.printf("tick_p95_ms=%.3f%n", pct(tickNs, 95));
    System.out.printf("tick_p99_ms=%.3f%n", pct(tickNs, 99));
    System.out.printf("tick_max_ms=%.3f%n", tickNs.get(n - 1) / 1e6);
    System.out.println("checksum=" + checksum); // defeat DCE
  }
  static double pct(List<Long> s, int p) {
    int i = Math.min(s.size() - 1, (int) Math.ceil(p / 100.0 * s.size()) - 1);
    return s.get(Math.max(0, i)) / 1e6;
  }
  static long doTick(Entity[] live, int tick) {
    long sum = 0;
    // Churn: short-lived entities/packets + chunk-section bytes.
    for (int i = 0; i < 1500; i++) {
      Entity e = new Entity(tick * 1500 + i);
      sum += (long) e.x + e.name.length() + e.data.length;
    }
    for (int i = 0; i < 8; i++) { byte[] section = new byte[4096]; section[0] = (byte) tick; sum += section[0]; }
    // Touch/rotate a slice of the live set (promotion + marking).
    for (int i = 0; i < 200; i++) {
      int idx = (tick * 200 + i) % live.length;
      sum += (long) live[idx].y;
      if (i % 50 == 0) live[idx] = new Entity(tick + i);
    }
    return sum;
  }
}
JAVA
"$JAVAC" -d "$OUT/work" "$OUT/work/TickSim.java"

# RSS wrapper (ru_maxrss KiB on Linux).
cat > "$OUT/work/time_v.py" <<'PY'
import resource, subprocess, sys
rc = subprocess.call(sys.argv[1:])
print("Maximum resident set size (kbytes): %d"
      % resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss, file=sys.stderr)
sys.exit(rc)
PY

# Probe each preset starts on THIS build; skip (loudly) if not.
declare -A FLAGS_OK
for p in "${PRESET_LIST[@]}"; do
  f="$(preset_flags "$p")"
  # shellcheck disable=SC2086
  if "$JAVA_ABS" $f -version >/dev/null 2>&1; then FLAGS_OK[$p]="$f";
  else echo "SKIP preset $p: does not start on this build ($f)" >&2; fi
done
[ "${#FLAGS_OK[@]}" -gt 0 ] || { echo "no preset starts" >&2; exit 1; }

get() { awk -F= -v k="$2" '$1==k{print $2}' "$1"; }

round=1
while [ "$round" -le "$RUNS" ]; do
  # Rotate order each round (interleave against drift).
  n=${#PRESET_LIST[@]}; start=$(( (round - 1) % n ))
  order=(); for ((i=0;i<n;i++)); do order+=("${PRESET_LIST[$(( (start+i)%n ))]}"); done
  for p in "${order[@]}"; do
    [ -n "${FLAGS_OK[$p]+x}" ] || continue
    log="$OUT/run-$p-$round.log"; gclog="$OUT/gc-$p-$round.log"; rc=0
    # shellcheck disable=SC2086
    python3 "$OUT/work/time_v.py" "$JAVA_ABS" "-Xms$XMX" "-Xmx$XMX" ${FLAGS_OK[$p]} \
      "-Xlog:gc,gc+stats:file=$gclog:time,uptime:filecount=0" \
      -cp "$OUT/work" TickSim "$SECONDS_RUN" > "$log" 2>&1 || rc=$?
    # GC pause stats. G1/Serial/Parallel: "GC(n) Pause ... 12.345ms".
    # ZGC has no such lines (pauses are sub-ms, reported only in the
    # gc+stats table "Young Pause: Pause Mark End 0.015 / 0.036 ... ms"
    # = avg/max pairs): count collections, max = largest table value,
    # total = sum of avg column (approx; compare total only within
    # the same collector family, max/tps/p95 across families).
    read -r gc_n gc_tot gc_max <<EOF
$(python3 - "$gclog" <<'PY' 2>/dev/null || echo "0 0 0"
import re, sys
pauses, zgc_max, zgc_avg_sum, collections = [], 0.0, 0.0, 0
for line in open(sys.argv[1], errors="replace"):
    m = re.search(r"Pause .* ([0-9.]+)ms$", line.strip())
    if m and "Pause:" not in line:
        pauses.append(float(m.group(1)))
    elif "Pause:" in line and line.rstrip().endswith("ms"):
        vals = [float(v) for v in re.findall(r"[0-9]+\.[0-9]+", line.split("Pause:",1)[1])]
        if vals:
            zgc_max = max(zgc_max, max(vals)); zgc_avg_sum += vals[0]
    if re.search(r"(Minor|Major) Collection \(.*\) [0-9.]+[MKGT]?B?\(?\d*%?\)?->[0-9.]+", line):
        collections += 1
if pauses:
    print(len(pauses), f"{sum(pauses):.1f}", f"{max(pauses):.1f}")
elif zgc_max or collections:
    print(collections, f"{zgc_avg_sum:.1f}", f"{zgc_max:.3f}")
else:
    print("0 0 0")
PY
)
EOF
    rss="$(awk '/Maximum resident set size/ {print $NF}' "$log" || true)"
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$p" "$round" \
      "$(get "$log" ticks)" "$(get "$log" tps)" \
      "$(get "$log" tick_p50_ms)" "$(get "$log" tick_p95_ms)" \
      "$(get "$log" tick_p99_ms)" "$(get "$log" tick_max_ms)" \
      "$gc_n" "$gc_tot" "$gc_max" "${rss:-n/a}" "$rc" >> "$CSV"
    echo "  round$round $p tps=$(get "$log" tps) p95=$(get "$log" tick_p95_ms)ms gc_pauses=$gc_n gc_max=${gc_max}ms rc=$rc"
    [ "$rc" -eq 0 ] || tail -3 "$log" >&2 || true
  done
  round=$((round + 1))
done

echo "== summary (median of $RUNS interleaved, xmx=$XMX, csv: $CSV)"
python3 - "$CSV" "$UNRELIABLE" <<'PY'
import csv, statistics, sys
rows = list(csv.DictReader(open(sys.argv[1])))
unreliable = sys.argv[2] == "1"
by = {}
for r in rows:
    if r["rc"] == "0" and r["tps"]:
        by.setdefault(r["preset"], []).append(r)
def med(rs, k): return statistics.median(float(r[k]) for r in rs)
base = by.get("baseline")
for p in sorted(by):
    rs = by[p]
    print(f"{p:12s} tps={med(rs,'tps'):8.1f} tick_p95={med(rs,'tick_p95_ms'):7.3f}ms "
          f"tick_max={med(rs,'tick_max_ms'):8.3f}ms gc_pause_max={med(rs,'gc_pause_max_ms'):7.1f}ms "
          f"gc_total={med(rs,'gc_pause_total_ms'):8.1f}ms rss={med(rs,'rss_kb')/1024:.0f}MB")
    if base and p != "baseline":
        d_tps = (med(rs,'tps') - med(base,'tps')) * 100 / med(base,'tps')
        d_p95 = (med(base,'tick_p95_ms') - med(rs,'tick_p95_ms')) * 100 / med(base,'tick_p95_ms')
        verdict = "WIN" if (d_tps >= 5 or d_p95 >= 5) else ("LOSE" if (d_tps <= -5 or d_p95 <= -5) else "noise (<5%)")
        print(f"  verdict vs baseline: tps {d_tps:+.1f}%  p95 {d_p95:+.1f}%  {verdict}")
if unreliable:
    print("UNRELIABLE: loadavg > cores during run — ignore verdicts, correctness smoke only.")
print("note: this machine only; Kirin 710 phone A/B (docs/BENCHMARK.md) decides defaults.")
PY

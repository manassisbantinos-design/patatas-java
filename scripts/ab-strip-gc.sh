#!/usr/bin/env bash
# A/B: strip variants x GC presets, one command, median verdict.
#
# Usage:
#   ab-strip-gc.sh --jre <jre-dir> [--variants stock,strip]
#       [--presets baseline,g1,g1-compact,zgc] [--pause-ms 100]
#       [--runs 3] [--xmx 700M|dynamic] [--out <dir>] [--keep]
#       [--jar <server.jar> --workdir <world-copy> [--settle 30]]
#   ab-strip-gc.sh --dry-run [--jre <jre-dir>] [same options]
#
# What it does, per variant (source JRE is NEVER mutated):
#   stock            copy as-is
#   strip            copy + strip-runtime.sh --apply (default profile)
#   strip-aggressive copy + --apply --aggressive --no-jfr (opt-in only:
#                    breaks AWT/ImageIO plugins, see strip-runtime.sh)
# Per variant x preset it then runs, --runs times (default 3):
#   * smoke workload (precompiled before stripping, so a stripped
#     image without javac still runs it): allocation churn +
#     duplicate strings + headless BufferedImage. Records wall ms,
#     peak RSS (GNU time -v when available, else n/a), exit code.
#     A variant that fails the smoke (e.g. aggressive/no-awt) is
#     reported FAILED, never silently dropped.
#   * if --jar given: benchmark-jre.sh boot/RSS/TPS per combo,
#     label "<variant>+<preset>", same CSV. --workdir must be a
#     throwaway world copy (benchmark-jre.sh semantics).
# GC flags come from gc-flags.sh probing THAT variant's java, so an
# unrecognized flag can never abort a run. "baseline" = no flags.
#
# --xmx dynamic = all MemAvailable at start (max dynamic, per
# Manassis 2026-12-25; re-measured every invocation, JVM heap is
# fixed once started). Default 700M = Kirin 710 phone-like heap.
#
# Verdict rules (docs/GC-TUNING.md / docs/BENCHMARK.md): medians of
# --runs; a combo only "wins" if smoke wall or idle RSS improves
# >=5% vs stock+baseline with no smoke failure. Anything smaller
# is noise. This script reports numbers; it does not change any
# default. Desktop x86_64 results prove nothing about the phone:
# re-run on the Android ARM64 runtime / Kirin 710 before shipping.
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$0")" && pwd)"
JRE="" VARIANTS="stock,strip" PRESETS="baseline,g1,g1-compact"
PAUSE_MS=100 RUNS=3 XMX="700M" OUT="" KEEP=0 DRY_RUN=0
JAR="" WORKDIR="" SETTLE=30

usage() { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --jre) JRE="${2:?--jre needs a dir}"; shift 2 ;;
    --variants) VARIANTS="${2:?}"; shift 2 ;;
    --presets) PRESETS="${2:?}"; shift 2 ;;
    --pause-ms) PAUSE_MS="${2:?}"; shift 2 ;;
    --runs) RUNS="${2:?}"; shift 2 ;;
    --xmx) XMX="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --jar) JAR="${2:?}"; shift 2 ;;
    --workdir) WORKDIR="${2:?}"; shift 2 ;;
    --settle) SETTLE="${2:?}"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$RUNS$SETTLE" in *[!0-9]*) echo "--runs/--settle must be integers" >&2; exit 2 ;; esac
[ "$RUNS" -ge 1 ] || { echo "--runs must be >= 1" >&2; exit 2; }
IFS=',' read -ra VARIANT_LIST <<< "$VARIANTS"
IFS=',' read -ra PRESET_LIST <<< "$PRESETS"
for v in "${VARIANT_LIST[@]}"; do
  case "$v" in stock|strip|strip-aggressive) ;;
    *) echo "unknown variant: $v (stock|strip|strip-aggressive)" >&2; exit 2 ;; esac
done
for p in "${PRESET_LIST[@]}"; do
  case "$p" in baseline|g1|g1-compact|zgc) ;;
    *) echo "unknown preset: $p (baseline|g1|g1-compact|zgc)" >&2; exit 2 ;; esac
done

# Dynamic heap: all currently-available RAM, measured once per run.
if [ "$XMX" = "dynamic" ]; then
  if [ -r /proc/meminfo ]; then
    AVAIL_MB="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
    [ -n "$AVAIL_MB" ] && [ "$AVAIL_MB" -gt 0 ] || { echo "cannot read MemAvailable" >&2; exit 1; }
    XMX="${AVAIL_MB}M"
    echo "xmx dynamic -> $XMX (all MemAvailable now; fixed for this JVM run)"
  else
    echo "--xmx dynamic needs /proc/meminfo (Linux/Android)" >&2; exit 1
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY RUN A/B plan (nothing copied or executed):"
  echo "  jre:      ${JRE:-<--jre required for a real run>}"
  echo "  variants: $VARIANTS  (copies only; source never mutated)"
  echo "  presets:  $PRESETS (pause-ms=$PAUSE_MS, probed per variant)"
  echo "  runs:     $RUNS per combo, median verdict, >=5% = win"
  echo "  xmx:      $XMX"
  echo "  smoke:    alloc churn + dup strings + BufferedImage"
  if [ -n "$JAR" ]; then
    echo "  server:   benchmark-jre.sh jar=$JAR workdir=${WORKDIR:-<temp>} settle=${SETTLE}s"
  else
    echo "  server:   skipped (no --jar); smoke/startup only"
  fi
  exit 0
fi

[ -n "$JRE" ] || { echo "--jre is required (or use --dry-run)" >&2; exit 2; }
[ -x "$JRE/bin/java" ] || { echo "not a JRE image (no bin/java): $JRE" >&2; exit 1; }
JRE_ABS="$(cd -P "$JRE" && pwd)"
case "$JRE_ABS" in
  /|/usr|/usr/*|/etc|/etc/*|/bin|/sbin|/lib|/lib/*|"$HOME")
    echo "refusing system/home JRE path: $JRE_ABS" >&2; exit 1 ;;
esac
if [ -n "$JAR" ]; then
  [ -f "$JAR" ] || { echo "jar not found: $JAR" >&2; exit 1; }
  [ -n "$WORKDIR" ] || { echo "--jar needs --workdir <throwaway world copy>" >&2; exit 2; }
fi

# Default OUT under cwd, not /tmp: variant copies are JRE-sized and
# /tmp is often a small tmpfs (512MB here) that fills mid-copy.
OUT="${OUT:-$PWD/patatas-ab-out-$(date +%Y%m%d%H%M%S)}"
mkdir -p "$OUT"
# Fail loud before copying if OUT cannot hold every variant copy.
JRE_MB="$(du -sm "$JRE_ABS" | awk '{print $1}')"
NEED_MB=$(( JRE_MB * ${#VARIANT_LIST[@]} + 64 ))
FREE_MB="$(df -Pm "$OUT" | awk 'NR==2 {print $4}')"
if [ -n "$FREE_MB" ] && [ "$FREE_MB" -lt "$NEED_MB" ]; then
  echo "not enough space in $OUT: need ~${NEED_MB}MB, free ${FREE_MB}MB (use --out <big-disk-dir>)" >&2
  exit 1
fi
CSV="$OUT/ab-strip-gc.csv"
echo "timestamp,variant,preset,run,jre_mb,smoke_ms,smoke_rss_kb,smoke_rc,flags" > "$CSV"
echo "out: $OUT"
echo "source jre: $JRE_ABS ($("$JRE_ABS/bin/java" -version 2>&1 | head -1))"

cleanup() { [ "$KEEP" -eq 1 ] || rm -rf "$OUT/variants" "$OUT/smoke"; }
trap cleanup EXIT

# --- Smoke workload, compiled with the STOCK javac before any strip ---
mkdir -p "$OUT/smoke"
cat > "$OUT/smoke/Smoke.java" <<'JAVA'
import java.awt.image.BufferedImage;
import java.util.*;
public class Smoke {
  public static void main(String[] a) throws Exception {
    long t0 = System.nanoTime();
    List<byte[]> keep = new ArrayList<>();
    List<String> strs = new ArrayList<>();
    for (int i = 0; i < 4000; i++) {
      keep.add(new byte[64 * 1024]);               // alloc churn
      if (keep.size() > 64) keep.remove(0);
      strs.add(new String("patatas-leaf-state-" + (i % 16))); // dup strings
    }
    BufferedImage img = new BufferedImage(256, 256, BufferedImage.TYPE_INT_ARGB);
    img.setRGB(1, 1, 0xFF00FF00);
    if (img.getRGB(1, 1) == 0 || strs.size() != 4000) System.exit(3);
    System.out.println("smoke_ms=" + (System.nanoTime() - t0) / 1_000_000);
  }
}
JAVA
if [ -x "$JRE_ABS/bin/javac" ]; then
  "$JRE_ABS/bin/javac" -d "$OUT/smoke" "$OUT/smoke/Smoke.java"
else
  echo "WARN no javac in source JRE: smoke falls back to java -version timing" >&2
fi

TIME_V=""
if /usr/bin/time -v true >/dev/null 2>&1; then TIME_V="/usr/bin/time -v"; fi
# RSS fallback without GNU time: python3 wrapper reports child
# ru_maxrss (KiB on Linux) in the same line format awk parses.
if [ -z "$TIME_V" ] && command -v python3 >/dev/null 2>&1; then
  cat > "$OUT/smoke/time_v.py" <<'PY'
import resource, subprocess, sys
rc = subprocess.call(sys.argv[1:])
print("Maximum resident set size (kbytes): %d"
      % resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss,
      file=sys.stderr)
sys.exit(rc)
PY
  TIME_V="python3 $OUT/smoke/time_v.py"
fi

now_ms() { date +%s%3N 2>/dev/null || echo $(( $(date +%s) * 1000 )); }

for variant in "${VARIANT_LIST[@]}"; do
  vdir="$OUT/variants/$variant"
  mkdir -p "$OUT/variants"
  echo "== variant $variant: copying JRE"
  cp -a "$JRE_ABS" "$vdir"
  case "$variant" in
    strip)            bash "$SCRIPT_DIR/strip-runtime.sh" --apply "$vdir" > "$OUT/strip-$variant.log" ;;
    strip-aggressive) bash "$SCRIPT_DIR/strip-runtime.sh" --apply --aggressive --no-jfr "$vdir" > "$OUT/strip-$variant.log" ;;
  esac
  jre_mb="$(du -sm "$vdir" | awk '{print $1}')"
  echo "== variant $variant: ${jre_mb}MB"

  for preset in "${PRESET_LIST[@]}"; do
    flags=""
    if [ "$preset" != "baseline" ]; then
      flags="$(bash "$SCRIPT_DIR/gc-flags.sh" --java "$vdir/bin/java" \
                 --preset "$preset" --pause-ms "$PAUSE_MS" 2>"$OUT/gc-$variant-$preset.log")" \
        || { echo "preset $preset does not start on $variant (see $OUT/gc-$variant-$preset.log)" >&2; continue; }
    fi
    # Word-splitting $flags is intended: gc-flags.sh emits one
    # space-separated line of validated -XX/-D options only.
    # shellcheck disable=SC2086
    set -- $flags

    run=1
    while [ "$run" -le "$RUNS" ]; do
      log="$OUT/smoke-$variant-$preset-$run.log"
      start="$(now_ms)"; rc=0
      if [ -f "$OUT/smoke/Smoke.class" ]; then
        $TIME_V "$vdir/bin/java" "-Xms$XMX" "-Xmx$XMX" "$@" \
          -cp "$OUT/smoke" Smoke > "$log" 2>&1 || rc=$?
      else
        $TIME_V "$vdir/bin/java" "-Xms$XMX" "-Xmx$XMX" "$@" \
          -version > "$log" 2>&1 || rc=$?
      fi
      smoke_ms=$(( $(now_ms) - start ))
      rss_kb="$(awk '/Maximum resident set size/ {print $NF}' "$log" 2>/dev/null || true)"
      printf '%s,%s,%s,%s,%s,%s,%s,%s,"%s"\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$variant" "$preset" "$run" \
        "$jre_mb" "$smoke_ms" "${rss_kb:-n/a}" "$rc" "$flags" >> "$CSV"
      echo "  $variant+$preset run$run smoke_ms=$smoke_ms rss_kb=${rss_kb:-n/a} rc=$rc"
      [ "$rc" -eq 0 ] || tail -3 "$log" >&2 || true
      run=$((run + 1))
    done

    if [ -n "$JAR" ]; then
      bash "$SCRIPT_DIR/benchmark-jre.sh" --java "$vdir/bin/java" \
        --jar "$JAR" --workdir "$WORKDIR" --runs "$RUNS" --xmx "$XMX" \
        --settle "$SETTLE" --csv "$OUT/ab-server.csv" \
        --label "$variant+$preset" -- "$@" \
        || echo "WARN server benchmark failed: $variant+$preset" >&2
    fi
  done
done

# --- Median summary + verdict vs stock+baseline (>=5% = win) ---
echo "== summary (median of $RUNS, csv: $CSV)"
awk -F, 'NR>1 {key=$2"+"$3; n[key]++; ms[key,n[key]]=$6; mb[key]=$5; if($8!=0) fail[key]=1}
  END {
    for (k in n) {
      # insertion sort of ms[k,*]
      for (i=2;i<=n[k];i++){v=ms[k,i];j=i-1;while(j>=1&&ms[k,j]>v){ms[k,j+1]=ms[k,j];j--}ms[k,j+1]=v}
      med = (n[k]%2) ? ms[k,(n[k]+1)/2] : (ms[k,n[k]/2]+ms[k,n[k]/2+1])/2
      printf "%-28s jre=%sMB smoke_median=%sms %s\n", k, mb[k], med, (fail[k]?"FAILED":"ok")
      if (k=="stock+baseline") base=med
      medians[k]=med
    }
    if (base>0) for (k in medians) if (k!="stock+baseline" && !fail[k]) {
      d=(base-medians[k])*100/base
      printf "verdict %-24s %+.1f%% vs stock+baseline %s\n", k, d, (d>=5?"WIN":(d<=-5?"LOSE":"noise (<5%)"))
    }
  }' "$CSV" | sort
echo "note: smoke/startup only unless --jar was given; phone A/B"
echo "(docs/BENCHMARK.md) decides defaults, not this summary."

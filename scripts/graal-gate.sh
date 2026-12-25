#!/usr/bin/env bash
# Graal JVMCI hard-gate evaluator (docs/GRAAL-JVMCI-EXPERIMENT.md).
# Terminal only. Does NOT build/run Graal, claim gain, or publish.
#
# Usage:
#   graal-gate.sh --check-jvmci --java <path-to-java>
#   graal-gate.sh --baseline-idle-mb 335 --graal-idle-mb 450 \
#     --baseline-peak-mb 700 --graal-peak-mb 850 --min-free-mb 500 \
#     --baseline-mspt 10 --graal-mspt 9 --baseline-tps 20 --graal-tps 20 \
#     --baseline-boot-s 81.9 --graal-boot-s 85 \
#     --soak-ok 1 --compat-ok 1
#   graal-gate.sh --self-test
#
# Gates (all must pass, Kirin 710, 3-run medians from BENCHMARK.md):
#   RAM:    graal idle <= baseline+150MB, peak <= baseline+200MB,
#           system free never <400MB  (kill gate)
#   MSPT:   improves >=5%, TPS >= baseline-0.2
#   Boot:   <= baseline+10%
#   Soak:   1h screen-off, no OOM/crash, temp <= baseline+3C (--soak-ok 1)
#   Compat: Leaf+Geyser/Floodgate+Chunky, hash unchanged (--compat-ok 1)
# Missing input = INCOMPLETE (exit 2), never PASS. Any fail = exit 1.
set -euo pipefail

JAVA=""; CHECK_JVMCI=0; SELF_TEST=0
declare -A V=()
while [ $# -gt 0 ]; do
  case "$1" in
    --check-jvmci) CHECK_JVMCI=1; shift ;;
    --self-test) SELF_TEST=1; shift ;;
    --java) JAVA="${2:?--java needs a path}"; shift 2 ;;
    --baseline-idle-mb|--graal-idle-mb|--baseline-peak-mb|--graal-peak-mb|\
    --min-free-mb|--baseline-mspt|--graal-mspt|--baseline-tps|--graal-tps|\
    --baseline-boot-s|--graal-boot-s|--soak-ok|--compat-ok)
      V["${1#--}"]="${2:?value required}"; shift 2 ;;
    -h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$SELF_TEST" -eq 1 ]; then
  echo "self-test: passing sample"
  "$0" --baseline-idle-mb 335 --graal-idle-mb 450 \
    --baseline-peak-mb 700 --graal-peak-mb 850 --min-free-mb 500 \
    --baseline-mspt 10 --graal-mspt 9 --baseline-tps 20 --graal-tps 20 \
    --baseline-boot-s 81.9 --graal-boot-s 85 --soak-ok 1 --compat-ok 1
  echo "self-test: RAM-fail sample (expect FAIL)"
  if "$0" --baseline-idle-mb 335 --graal-idle-mb 600 \
    --baseline-peak-mb 700 --graal-peak-mb 850 --min-free-mb 500 \
    --baseline-mspt 10 --graal-mspt 9 --baseline-tps 20 --graal-tps 20 \
    --baseline-boot-s 81.9 --graal-boot-s 85 --soak-ok 1 --compat-ok 1; then
    echo "self-test FAILED: RAM breach passed" >&2; exit 1
  fi
  echo "self-test OK"; exit 0
fi

if [ "$CHECK_JVMCI" -eq 1 ]; then
  [ -n "$JAVA" ] && [ -x "$JAVA" ] || { echo "--java <executable> required" >&2; exit 2; }
  "$JAVA" -version 2>&1 | head -1
  flags="$("$JAVA" -XX:+UnlockExperimentalVMOptions -XX:+PrintFlagsFinal -version 2>&1 || true)"
  echo "$flags" | grep -iE 'EnableJVMCI|UseJVMCICompiler' || echo "JVMCI flags: NOT FOUND"
  if "$JAVA" -XX:+UnlockExperimentalVMOptions -XX:+EnableJVMCI \
       -XX:+UseJVMCICompiler -version >/dev/null 2>&1; then
    echo "JVMCI compiler flags: START (compiler jars still required; no Graal claim)"
  else
    echo "JVMCI compiler flags: REJECTED on this build"; exit 1
  fi
  exit 0
fi

REQ=(baseline-idle-mb graal-idle-mb baseline-peak-mb graal-peak-mb min-free-mb
     baseline-mspt graal-mspt baseline-tps graal-tps
     baseline-boot-s graal-boot-s soak-ok compat-ok)
missing=0
for k in "${REQ[@]}"; do
  [ -n "${V[$k]:-}" ] || { echo "INCOMPLETE missing --$k" >&2; missing=1; }
done
[ "$missing" -eq 0 ] || exit 2
for k in "${REQ[@]}"; do
  case "${V[$k]}" in *[!0-9.]*) echo "not numeric: --$k=${V[$k]}" >&2; exit 2 ;; esac
done

# awk does all comparisons (floats); prints gate lines, exit = fail count>0
awk -v bi="${V[baseline-idle-mb]}" -v gi="${V[graal-idle-mb]}" \
    -v bp="${V[baseline-peak-mb]}" -v gp="${V[graal-peak-mb]}" \
    -v mf="${V[min-free-mb]}" -v bm="${V[baseline-mspt]}" -v gm="${V[graal-mspt]}" \
    -v bt="${V[baseline-tps]}" -v gt="${V[graal-tps]}" \
    -v bb="${V[baseline-boot-s]}" -v gb="${V[graal-boot-s]}" \
    -v soak="${V[soak-ok]}" -v compat="${V[compat-ok]}" '
function gate(name, ok, detail) {
  printf "%s %-8s %s\n", (ok ? "PASS" : "FAIL"), name, detail
  if (!ok) fails++
}
BEGIN {
  gate("RAM-idle", gi <= bi+150, sprintf("graal %gMB <= baseline %g+150", gi, bi))
  gate("RAM-peak", gp <= bp+200, sprintf("graal %gMB <= baseline %g+200", gp, bp))
  gate("RAM-free", mf >= 400,    sprintf("min free %gMB >= 400", mf))
  imp = (bm > 0) ? (bm-gm)/bm*100 : 0
  gate("MSPT", imp >= 5, sprintf("improvement %.1f%% >= 5%%", imp))
  gate("TPS", gt >= bt-0.2, sprintf("graal %g >= baseline %g-0.2", gt, bt))
  gate("BOOT", gb <= bb*1.10, sprintf("graal %gs <= baseline %gs+10%%", gb, bb))
  gate("SOAK", soak == 1, "1h screen-off no OOM/crash temp ok")
  gate("COMPAT", compat == 1, "Leaf+Geyser+Chunky hash unchanged")
  if (fails) { printf "GRAAL GATE: FAIL (%d) -> drop branch\n", fails; exit 1 }
  print "GRAAL GATE: PASS (all gates; phone A/B medians only)"
}'

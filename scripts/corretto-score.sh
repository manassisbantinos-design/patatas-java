#!/usr/bin/env bash
# Score a Corretto/Dragonwell cherry-pick candidate patch against the
# rubric in docs/PATCH-CHERRYPICK-QUEUE.md (keep >= 6/10).
#
# Usage:
#   corretto-score.sh [--base <jdk25u-checkout>] [--applies clean|context|rewrite]
#                     [--hot yes|no] [--default-change] [--flag-gated]
#                     <patch> [patch...]
#   corretto-score.sh --self-test
#
# Rubric (Batch J):
#   applies clean to jdk25u base +3 (context-only +1, rewrite 0)
#   Leaf hot path (GC/classload/aarch64 codegen/intrinsics) +3
#   bionic-safe, no new native deps / glibc-only calls +2
#   small (<300 changed lines) +2; >1000 lines -3
#   server-class CPU assumptions (SVE, many GC threads) -4
#   changes default behaviour -2 unless flag-gated
#
# Heuristics only: path/keyword scans guess hot/bionic/server traits.
# --hot/--default-change/--flag-gated override the guess; --base runs
# a real `git apply --check`. Score never proves gain: kept patches
# still go through one-per-CI-build A/B on Kirin 710 (queue doc).
set -euo pipefail

BASE="" APPLIES="" HOT="" DEFAULT_CHANGE=0 FLAG_GATED=0 SELF_TEST=0
PATCHES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE="${2:?--base needs a dir}"; shift 2 ;;
    --applies) APPLIES="${2:?}"; shift 2 ;;
    --hot) HOT="${2:?}"; shift 2 ;;
    --default-change) DEFAULT_CHANGE=1; shift ;;
    --flag-gated) FLAG_GATED=1; shift ;;
    --self-test) SELF_TEST=1; shift ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown argument: $1" >&2; exit 2 ;;
    *) PATCHES+=("$1"); shift ;;
  esac
done

score_one() {
  local patch="$1" score=0 notes=()
  [ -f "$patch" ] || { echo "not a file: $patch" >&2; return 1; }

  # Applies: real check if --base, else --applies, else unknown=0.
  if [ -n "$BASE" ]; then
    if git -C "$BASE" apply --check "$(readlink -f "$patch")" 2>/dev/null; then
      score=$((score+3)); notes+=("applies clean +3")
    else
      notes+=("applies: git apply --check FAILED +0 (context/rewrite?)")
    fi
  elif [ "$APPLIES" = clean ]; then score=$((score+3)); notes+=("applies clean (declared) +3")
  elif [ "$APPLIES" = context ]; then score=$((score+1)); notes+=("applies context-only +1")
  elif [ "$APPLIES" = rewrite ]; then notes+=("applies rewrite +0")
  else notes+=("applies unknown (pass --base or --applies) +0"); fi

  # Hot path: changed-file paths in GC/classload/aarch64/intrinsics.
  local hot=0
  if grep -E '^\+\+\+ ' "$patch" | grep -qiE 'gc/|g1|zgc|classLoader|cds|aarch64|intrinsic|codegen|compiler/|runtime/|string|array'; then hot=1; fi
  [ "$HOT" = yes ] && hot=1; [ "$HOT" = no ] && hot=0
  if [ "$hot" = 1 ]; then score=$((score+3)); notes+=("hot path +3"); else notes+=("cold path +0"); fi

  # Bionic safety: added lines pulling glibc-only headers/calls/deps.
  if grep -E '^\+' "$patch" | grep -qE '#include <(execinfo|gnu/|malloc\.h|sys/syscall)|dlvsym|getifaddrs|pthread_attr_setaffinity|-l(glibc|nss)|__GLIBC__'; then
    notes+=("bionic risk: glibc-only symbol/header in added lines +0")
  else
    score=$((score+2)); notes+=("bionic-safe (no glibc markers) +2")
  fi

  # Size: changed lines (+/- excluding file headers).
  local lines
  lines=$(grep -cE '^[+-]' "$patch" || true)
  lines=$((lines - 2 * $(grep -cE '^\+\+\+ ' "$patch" || true)))
  if [ "$lines" -lt 300 ]; then score=$((score+2)); notes+=("small ${lines} lines +2")
  elif [ "$lines" -gt 1000 ]; then score=$((score-3)); notes+=("huge ${lines} lines -3")
  else notes+=("medium ${lines} lines +0"); fi

  # Server-class CPU assumptions.
  if grep -E '^\+' "$patch" | grep -qiE '\bSVE\b|sve_|ParallelGCThreads.*(16|32|64)|NUMA|graviton|kunpeng'; then
    score=$((score-4)); notes+=("server CPU assumption -4")
  fi

  # Default behaviour change (declared, or flag default flip in diff).
  local defchg=$DEFAULT_CHANGE
  if grep -E '^\+' "$patch" | grep -qE 'define_pd_global|product\(.*,[[:space:]]*(true|false),|FLAG.*default'; then defchg=1; fi
  if [ "$defchg" = 1 ] && [ "$FLAG_GATED" = 0 ]; then
    score=$((score-2)); notes+=("default behaviour change, not flag-gated -2")
  elif [ "$defchg" = 1 ]; then notes+=("default change but flag-gated +0"); fi

  # Vendor/AWS noise: warn, rubric gives no points either way.
  if grep -qiE '^\+.*(amazon|aws|corretto|vendor)' "$patch"; then
    notes+=("WARN vendor/AWS strings present - strip before queueing")
  fi

  local verdict="DROP (<6)"
  [ "$score" -ge 6 ] && verdict="KEEP candidate (>=6, A/B still required)"
  echo "== $patch"
  printf '   %s\n' "${notes[@]}"
  echo "   SCORE $score/10 -> $verdict"
  echo "   Header: Score: $score/10 (${notes[*]})"
}

if [ "$SELF_TEST" = 1 ]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  cat > "$tmp/good.patch" <<'EOF'
--- a/src/hotspot/share/gc/g1/g1Policy.cpp
+++ b/src/hotspot/share/gc/g1/g1Policy.cpp
@@ -1 +1 @@
-old pause calc
+new pause calc
EOF
  cat > "$tmp/bad.patch" <<'EOF'
--- a/src/hotspot/share/runtime/os.cpp
+++ b/src/hotspot/share/runtime/os.cpp
@@ -1 +1 @@
-old
+#include <execinfo.h>
+// SVE graviton path, amazon vendor string
EOF
  out=$(APPLIES=clean score_one "$tmp/good.patch")
  echo "$out"; grep -q "SCORE 10/10" <<<"$out" || { echo "self-test good FAILED" >&2; exit 1; }
  out=$(score_one "$tmp/bad.patch")
  echo "$out"; grep -qE "SCORE -?[0-9]+/10 -> DROP" <<<"$out" || { echo "self-test bad FAILED" >&2; exit 1; }
  echo "self-test OK"
  exit 0
fi

[ "${#PATCHES[@]}" -gt 0 ] || { echo "no patch given (or --self-test)" >&2; exit 2; }
for p in "${PATCHES[@]}"; do score_one "$p"; done

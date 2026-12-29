#!/usr/bin/env bash
# Fixture tests for scripts/arm-flags.sh (audit 2026-12-29).
# The inject gate used to reject only -march=armv8.[1-9]/+lse/
# UseLSE/-mcpu, so a recipe carrying -march=armv8-a+crypto
# (optional extension on ARMv8.0, SIGILL risk on Kirin 710 per
# docs/ARM-FLAGS.md), -march=armv9-a, -march=native or +sve
# was happily wired and reported OK. It also wired files one
# by one, so a dangerous flag in a later script left earlier
# scripts already modified. Both are pinned here.
#
# Fixtures only (mktemp, deleted on exit): fake recipe scripts
# are never executed, only grep/awk-processed by arm-flags.sh.
# Nothing is built or shipped. Run: bash scripts/test-arm-flags.sh
set -uo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; [ -f "$TMP/out" ] && sed 's/^/    /' "$TMP/out"; }

ARM=scripts/arm-flags.sh

# --- Baseline config -----------------------------------------
bash $ARM --check >"$TMP/out" 2>&1 \
  && grep -q 'OK baseline CFLAGS: -moutline-atomics' "$TMP/out" \
  && ok "--check passes, baseline is exactly -moutline-atomics" \
  || bad "--check / baseline"
[ "$(bash $ARM 2>/dev/null)" = "-moutline-atomics" ] \
  && ok "default print is exactly -moutline-atomics" \
  || bad "default print"

mk_recipe() { # <dir> <extra-line>
  mkdir -p "$1"
  printf '#!/bin/sh\n%s\n./configure --with-extra-cflags="$CFLAGS"\n' "$2" \
    > "$1/recipe.sh"
}

# --- Safe recipe: wired once, idempotent ---------------------
mk_recipe "$TMP/safe" 'CFLAGS="-march=armv8-a -O2"'
bash $ARM --inject "$TMP/safe" >"$TMP/out" 2>&1 \
  && grep -qF 'export CFLAGS="${CFLAGS:-} -moutline-atomics"' "$TMP/safe/recipe.sh" \
  && ok "safe armv8-a recipe wired" || bad "safe recipe wiring"
bash $ARM --inject "$TMP/safe" >"$TMP/out" 2>&1 \
  && [ "$(grep -c 'moutline-atomics' "$TMP/safe/recipe.sh")" = 1 ] \
  && ok "second inject idempotent (one export line)" \
  || bad "idempotency"

# Comment-only mention of a dangerous flag is documentation,
# not a build flag: still wired (existing behavior, pinned).
mk_recipe "$TMP/comment" '# never add +lse or -march=armv8.2-a here'
bash $ARM --inject "$TMP/comment" >"$TMP/out" 2>&1 \
  && grep -q 'moutline-atomics' "$TMP/comment/recipe.sh" \
  && ok "comment-only +lse mention does not block wiring" \
  || bad "comment-only mention"

# --- Dangerous recipes: fail, file byte-identical ------------
danger_case() { # <label> <line>
  local dir="$TMP/danger-$1"
  mk_recipe "$dir" "$2"
  cp "$dir/recipe.sh" "$dir/before.sh"
  if bash $ARM --inject "$dir" >"$TMP/out" 2>&1; then
    bad "$1 rejected (inject unexpectedly succeeded)"
  elif cmp -s "$dir/recipe.sh" "$dir/before.sh"; then
    ok "$1 rejected, recipe unchanged"
  else
    bad "$1 rejected but recipe was modified"
  fi
}
danger_case armv82   'CFLAGS="-march=armv8.2-a"'
danger_case armv9    'CFLAGS="-march=armv9-a"'
danger_case native   'CFLAGS="-march=native"'
danger_case crypto   'CFLAGS="-march=armv8-a+crypto"'
danger_case lse      'CFLAGS="-march=armv8-a+lse"'
danger_case sve      'CFLAGS="-march=armv8-a+sve"'
danger_case dotprod  'CFLAGS="-march=armv8-a+dotprod"'
danger_case fp16     'CFLAGS="-march=armv8-a+fp16"'
danger_case uselSe  'JAVA_OPTS="-XX:+UseLSE"'
danger_case usesve   'JAVA_OPTS="-XX:+UseSVE"'
danger_case mcpu     'CFLAGS="-mcpu=cortex-a73"'

# --- Pre-scan atomicity: safe first, dangerous later ---------
mkdir -p "$TMP/mixed"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/mixed/a-safe.sh"
printf '#!/bin/sh\nCFLAGS="-march=armv8-a+crypto"\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/mixed/z-danger.sh"
cp "$TMP/mixed/a-safe.sh" "$TMP/mixed/a-before.sh"
if bash $ARM --inject "$TMP/mixed" >"$TMP/out" 2>&1; then
  bad "mixed safe+dangerous rejected (inject succeeded)"
elif cmp -s "$TMP/mixed/a-safe.sh" "$TMP/mixed/a-before.sh"; then
  ok "mixed: rejected before wiring, safe script untouched"
else
  bad "mixed: safe script was wired before failure (not atomic)"
fi

# --- No recipe script: fail loud, nothing pretended ----------
mkdir -p "$TMP/empty"
printf '#!/bin/sh\necho hi\n' > "$TMP/empty/other.sh"
bash $ARM --inject "$TMP/empty" >"$TMP/out" 2>&1 \
  && bad "no --with-extra-cflags script fails" \
  || ok "no --with-extra-cflags script fails loud"

echo "--- $pass passed, $fail failed"
[ "$fail" = 0 ]

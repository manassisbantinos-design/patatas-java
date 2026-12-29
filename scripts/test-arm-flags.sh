#!/usr/bin/env bash
# Fixture tests for scripts/arm-flags.sh (audit 2026-12-29).
# The inject gate used to reject only -march=armv8.[1-9]/+lse/
# UseLSE/-mcpu, so a recipe carrying -march=armv8-a+crypto
# (optional extension on ARMv8.0, SIGILL risk on Kirin 710 per
# docs/ARM-FLAGS.md), -march=armv9-a, -march=native or +sve
# was happily wired and reported OK. It also wired files one
# by one, so a dangerous flag in a later script left earlier
# scripts already modified. Both are pinned here. Later same
# day: pre-scan also covered only configure-bearing scripts,
# so a dangerous flag exported by a helper/global script
# slipped through; that shape is pinned below too.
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
danger_case vararch  'ARCH=8.2; CFLAGS="-march=armv$ARCH-a"'
danger_case varext   'EXT=lse; CFLAGS="-march=armv8-a+$EXT"'
danger_case varmcpu  'CFLAGS="-mcpu=$CPU"'

# --- Dangerous flag in a NON-configure helper script --------
# Regression (2026-12-29): pre-scan used to cover only scripts
# containing --with-extra-cflags, so a helper exporting
# CFLAGS="-march=armv8.2-a" (forwarded by the configure script
# via $CFLAGS) was wired and reported OK, despite the header
# promising a scan of ANY recipe script. Helper must block,
# configure script must stay byte-identical; a comment-only
# mention in a helper must not block.
mkdir -p "$TMP/helper-danger/sub"
printf '#!/bin/sh\nexport CFLAGS="-march=armv8.2-a"\n' \
  > "$TMP/helper-danger/sub/ci_build_global.sh"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/helper-danger/build_jdk.sh"
cp "$TMP/helper-danger/build_jdk.sh" "$TMP/helper-danger/before.sh"
if bash $ARM --inject "$TMP/helper-danger" >"$TMP/out" 2>&1; then
  bad "dangerous helper script rejected (inject succeeded)"
elif cmp -s "$TMP/helper-danger/build_jdk.sh" "$TMP/helper-danger/before.sh"; then
  ok "dangerous nested helper rejected, configure script untouched"
else
  bad "dangerous helper rejected but configure script modified"
fi
mkdir -p "$TMP/helper-comment"
printf '#!/bin/sh\n# never export -march=armv8.2-a or +crypto here\n' \
  > "$TMP/helper-comment/ci_build_global.sh"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/helper-comment/build_jdk.sh"
bash $ARM --inject "$TMP/helper-comment" >"$TMP/out" 2>&1 \
  && grep -q 'moutline-atomics' "$TMP/helper-comment/build_jdk.sh" \
  && ok "comment-only helper mention does not block wiring" \
  || bad "comment-only helper mention"

# --- Dangerous flag added by a recipe patch ------------------
# Regression (2026-12-29): pre-scan covered only *.sh, so a
# patches/*.diff adding -march=armv8.2-a+lse to a makefile/.m4
# was wired and reported OK. Added lines of *.diff/*.patch must
# block (configure script untouched); a patch REMOVING a
# dangerous flag, or adding only a comment mentioning one,
# must not block.
mkdir -p "$TMP/patch-danger/patches"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/patch-danger/build.sh"
printf -- '--- a/make/flags.m4\n+++ b/make/flags.m4\n@@\n-EXTRA_CFLAGS="-march=armv8-a"\n+EXTRA_CFLAGS="-march=armv8.2-a+lse"\n' \
  > "$TMP/patch-danger/patches/evil.diff"
cp "$TMP/patch-danger/build.sh" "$TMP/patch-danger/before.sh"
if bash $ARM --inject "$TMP/patch-danger" >"$TMP/out" 2>&1; then
  bad "dangerous added patch line rejected (inject succeeded)"
elif cmp -s "$TMP/patch-danger/build.sh" "$TMP/patch-danger/before.sh"; then
  ok "dangerous added .diff line rejected, configure script untouched"
else
  bad "dangerous .diff rejected but configure script modified"
fi
mkdir -p "$TMP/patch-danger2"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/patch-danger2/build.sh"
printf -- '+++ b/make/flags.m4\n+EXTRA_CFLAGS="-march=armv8-a+crypto"\n' \
  > "$TMP/patch-danger2/evil.patch"
bash $ARM --inject "$TMP/patch-danger2" >"$TMP/out" 2>&1 \
  && bad "dangerous added .patch line rejected (inject succeeded)" \
  || ok "dangerous added .patch line rejected"
mkdir -p "$TMP/patch-removes/patches"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/patch-removes/build.sh"
printf -- '--- a/make/flags.m4\n+++ b/make/flags.m4\n@@\n-EXTRA_CFLAGS="-march=armv8.2-a+lse"\n+# never add -march=armv8.2-a or +crypto here\n+EXTRA_CFLAGS="-march=armv8-a"\n' \
  > "$TMP/patch-removes/patches/fix.diff"
bash $ARM --inject "$TMP/patch-removes" >"$TMP/out" 2>&1 \
  && grep -q 'moutline-atomics' "$TMP/patch-removes/build.sh" \
  && ok "patch removing dangerous flag (comment mention) does not block" \
  || bad "patch removing dangerous flag blocked"

# --- Dangerous flag in a direct Makefile/*.mk/*.m4 ----------
# Regression (2026-12-29): pre-scan covered *.sh + patch added
# lines only, so a Makefile/*.mk/*.m4 shipped in the recipe dir
# setting CFLAGS="-march=armv8.2-a+lse" was wired and reported
# OK. Each shape must block (configure script untouched);
# comment/dnl mentions and the armv8-a floor must not block.
make_danger() { # <label> <relpath> <line>
  local dir="$TMP/make-$1"
  mkdir -p "$dir/$(dirname "$2")"
  printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
    > "$dir/build.sh"
  printf '%s\n' "$3" > "$dir/$2"
  cp "$dir/build.sh" "$dir/before.sh"
  if bash $ARM --inject "$dir" >"$TMP/out" 2>&1; then
    bad "dangerous $2 rejected (inject succeeded)"
  elif cmp -s "$dir/build.sh" "$dir/before.sh"; then
    ok "dangerous $2 rejected, configure script untouched"
  else
    bad "dangerous $2 rejected but configure script modified"
  fi
}
make_danger makefile  Makefile        'CFLAGS += -march=armv8.2-a+lse'
make_danger mk        sub/flags.mk    'CFLAGS += -march=armv8-a+crypto'
make_danger m4        make/flags.m4   'EXTRA_CFLAGS="-mcpu=cortex-a73"'
make_danger gnumake   GNUmakefile     'JAVA_OPTS = -XX:+UseLSE'
mkdir -p "$TMP/make-safe"
printf '#!/bin/sh\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/make-safe/build.sh"
printf '# never add -march=armv8.2-a or +crypto\nCFLAGS += -march=armv8-a -O2 # floor only, no +lse\n' \
  > "$TMP/make-safe/Makefile"
printf 'dnl never add -march=native or UseSVE here\nEXTRA_CFLAGS="-march=armv8-a" dnl no +sve\n' \
  > "$TMP/make-safe/flags.m4"
bash $ARM --inject "$TMP/make-safe" >"$TMP/out" 2>&1 \
  && grep -q 'moutline-atomics' "$TMP/make-safe/build.sh" \
  && ok "safe Makefile/.m4 (comment+dnl mentions, armv8-a) does not block" \
  || bad "safe Makefile/.m4 blocked"

# --- Split spellings: continuation + quote concatenation -----
# -march=armv\<newline>8.2-a and '-march=armv'8.2-a build the
# same flag at runtime; the scan copy is normalized (continuations
# joined, quotes dropped) so both must block, while a split
# armv8-a floor spelling must not.
mkdir -p "$TMP/cont-danger"
printf '#!/bin/sh\nCFLAGS="-march=armv\\\n8.2-a"\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/cont-danger/recipe.sh"
bash $ARM --inject "$TMP/cont-danger" >"$TMP/out" 2>&1 \
  && bad "continuation-split armv8.2 rejected" \
  || ok "continuation-split -march=armv8.2 rejected"
danger_case quoteconcat "CFLAGS='-march=armv'8.2-a"
mkdir -p "$TMP/cont-safe"
printf '#!/bin/sh\nCFLAGS="-march=armv\\\n8-a -O2"\n./configure --with-extra-cflags="$CFLAGS"\n' \
  > "$TMP/cont-safe/recipe.sh"
bash $ARM --inject "$TMP/cont-safe" >"$TMP/out" 2>&1 \
  && grep -q 'moutline-atomics' "$TMP/cont-safe/recipe.sh" \
  && ok "continuation-split armv8-a floor does not block" \
  || bad "continuation-split armv8-a blocked"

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

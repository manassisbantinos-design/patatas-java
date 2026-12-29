#!/usr/bin/env bash
# Integration test for ALL Patatas Java gates together
# (audit 2026-12-29): native-compression (libdeflate/zstd),
# AppCDS, jlink-trim. The per-gate tests prove each gate alone;
# this proves the interactions:
#
#   1. Default-off = stock: real configs are off, --check says
#      OFF, nothing is emitted for a consumer to consume
#      (appcds --flags empty, jlink --modules empty, native
#      .so ABSENT), and a stock image fixture passes every
#      --verify-dir as BASELINE/ABSENT while --require fails
#      for every gate (nothing may claim it shipped).
#   2. Env leakage cannot flip a gate: exporting
#      PATATAS_APPCDS=on etc. in the shell still reads the
#      config file (off), so CI env cannot silently enable.
#   3. Fingerprint invalidation ordering: an archive trained
#      against lib/modules v1 passes; simulating a jlink
#      trim / JRE rebuild (lib/modules bytes change, manifest
#      + config untouched) must FAIL verify even though
#      manifest and config still agree with each other;
#      re-pinning to the new image (retrain) passes again.
#      Archive-only staging (no lib/modules) must say the
#      fingerprint was NOT checked against an image.
#   4. Gates flip independently: AppCDS on does not emit a
#      jlink module list; jlink on does not emit CDS flags;
#      native stays ABSENT-ok while the others are on.
#
# Fixtures only (mktemp, deleted on exit): the "archive" is a
# blob + manifest, lib/modules is dummy bytes. Nothing here
# is a real .jsa/.so/trimmed image and nothing is claimed
# shipped. Run: bash scripts/test-gates-integration.sh
set -uo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; [ -f "$TMP/out" ] && sed 's/^/    /' "$TMP/out"; }
expect() { # <want-rc:0|1> <label> <cmd...>
  local want="$1" label="$2"; shift 2
  "$@" >"$TMP/out" 2>&1; local rc=$?
  if { [ "$want" = 0 ] && [ "$rc" = 0 ]; } || { [ "$want" != 0 ] && [ "$rc" != 0 ]; }; then
    ok "$label (rc=$rc)"
  else bad "$label (want rc~$want, got $rc)"; fi
}
grep_out() { # <label> <pattern>
  if grep -q "$2" "$TMP/out"; then ok "$1"; else bad "$1 (missing: $2)"; fi
}

NAT=scripts/native-compression.sh
CDS=scripts/appcds.sh
JLK=scripts/jlink-trim.sh

# --- 1. Default-off = stock, real configs -------------------
grep -qx 'PATATAS_NATIVE_COMPRESSION="off"' config/native-compression.env \
  && grep -qx 'PATATAS_APPCDS="off"' config/appcds.env \
  && grep -qx 'PATATAS_JLINK_TRIM="off"' config/jlink-trim.env \
  && ok "all three real configs default off" || bad "a real config is not default off"

expect 0 "native --check off" bash $NAT --check; grep_out "native says OFF" 'OFF (default)'
expect 0 "appcds --check off" bash $CDS --check; grep_out "appcds says OFF" 'OFF (default)'
expect 0 "jlink --check off"  bash $JLK --check; grep_out "jlink says OFF" 'OFF (default)'

[ -z "$(bash $CDS --flags 2>/dev/null)" ] \
  && ok "appcds --flags empty stdout when off (stock boot)" \
  || bad "appcds --flags emitted something when off"
[ -z "$(bash $JLK --modules 2>/dev/null)" ] \
  && ok "jlink --modules empty stdout when off (stock image)" \
  || bad "jlink --modules emitted something when off"
expect 0 "native --plan" bash $NAT --plan; grep_out "native plan states ABSENT" 'ABSENT'
expect 0 "appcds --plan" bash $CDS --plan; grep_out "appcds plan states ABSENT" 'ABSENT'
grep_out "appcds plan states train-after-final-image order" 'FINAL image first'
expect 0 "jlink --plan" bash $JLK --plan; grep_out "jlink plan states off/stock" 'off = recipe unchanged'

# Stock image fixture: required + forbidden (tooling) modules,
# dummy lib/modules, no .jsa, no native .so.
STOCK="$TMP/stock"; mkdir -p "$STOCK/lib"
REQ="java.base java.compiler java.desktop java.instrument java.logging java.management java.naming java.net.http java.prefs java.scripting java.sql java.xml jdk.charsets jdk.crypto.ec jdk.management jdk.unsupported"
printf 'MODULES="%s jdk.jlink jdk.jshell jdk.jconsole"\n' "$REQ" > "$STOCK/release"
printf 'stock-lib-modules-v1' > "$STOCK/lib/modules"

expect 0 "stock: native verify ABSENT ok"  bash $NAT --verify-dir "$STOCK"
grep_out "stock: native reports ABSENT not present" 'ABSENT libdeflate.so'
expect 1 "stock: native --require fails (not shipped)" bash $NAT --verify-dir "$STOCK" --require
expect 0 "stock: appcds verify ABSENT ok"  bash $CDS --verify-dir "$STOCK"
grep_out "stock: appcds reports ABSENT" 'ABSENT patatas-leaf.jsa'
expect 1 "stock: appcds --require fails (not shipped)" bash $CDS --verify-dir "$STOCK" --require
expect 0 "stock: jlink verify BASELINE ok" bash $JLK --verify-dir "$STOCK"
grep_out "stock: jlink reports BASELINE + candidates" 'BASELINE.*jdk.jlink'
expect 1 "stock: jlink --require fails (not trimmed)" bash $JLK --verify-dir "$STOCK" --require

# --- 2. Env leakage cannot flip a gate ----------------------
expect 0 "env PATATAS_APPCDS=on still reads config" \
  env PATATAS_APPCDS=on bash $CDS --check
grep_out "appcds still OFF despite env" 'OFF (default)'
expect 0 "env PATATAS_JLINK_TRIM=on still reads config" \
  env PATATAS_JLINK_TRIM=on bash $JLK --check
grep_out "jlink still OFF despite env" 'OFF (default)'
expect 0 "env PATATAS_NATIVE_COMPRESSION=on still reads config" \
  env PATATAS_NATIVE_COMPRESSION=on bash $NAT --check
grep_out "native still OFF despite env" 'OFF (default)'

# --- 3. Fingerprint invalidation: trim/rebuild stales CDS ---
JAR_SHA="$(printf 'a%.0s' $(seq 64))"
IMG="$TMP/img"; mkdir -p "$IMG/lib"
printf 'lib-modules-before-trim' > "$IMG/lib/modules"
FP1="$(sha256sum "$IMG/lib/modules" | awk '{print $1}')"
head -c 8192 /dev/urandom > "$IMG/patatas-leaf.jsa"
mk_cds_env() { # <file> <fingerprint>
  cat > "$1" <<EOF
PATATAS_APPCDS="on"
PATATAS_APPCDS_MODE="dynamic"
PATATAS_APPCDS_ARCHIVE="patatas-leaf.jsa"
PATATAS_APPCDS_XSHARE="auto"
PATATAS_APPCDS_JAR_SHA256="$JAR_SHA"
PATATAS_APPCDS_JRE_FINGERPRINT="$2"
PATATAS_APPCDS_COMPACT_HEADERS="on"
EOF
}
mk_manifest() { # <fingerprint>
  cat > "$IMG/patatas-leaf.jsa.manifest" <<EOF
jar_sha256=$JAR_SHA
jre_fingerprint=$1
compact_headers=on
xshare=auto
EOF
}
mk_cds_env "$TMP/cds-on.env" "$FP1"; mk_manifest "$FP1"
expect 0 "archive trained on this image passes --require" \
  env PATATAS_APPCDS_ENV_FILE="$TMP/cds-on.env" bash $CDS --verify-dir "$IMG" --require
grep_out "fingerprint checked against actual lib/modules" 'fingerprint matches actual image'

# Simulate jlink trim / JRE rebuild: image changes, pins do not.
printf 'lib-modules-after-trim-different' > "$IMG/lib/modules"
expect 1 "trim/rebuild stales archive: verify fails despite manifest==config" \
  env PATATAS_APPCDS_ENV_FILE="$TMP/cds-on.env" bash $CDS --verify-dir "$IMG" --require
grep_out "failure names stale archive + retrain" 'stale archive.*retrain'
# Present-but-wrong fails even with the default-off config.
expect 1 "stale archive fails even when gate off" bash $CDS --verify-dir "$IMG"

# Retrain simulation: re-pin manifest + config to the new image.
FP2="$(sha256sum "$IMG/lib/modules" | awk '{print $1}')"
mk_cds_env "$TMP/cds-on2.env" "$FP2"; mk_manifest "$FP2"
expect 0 "re-pinned (retrained) archive passes again" \
  env PATATAS_APPCDS_ENV_FILE="$TMP/cds-on2.env" bash $CDS --verify-dir "$IMG" --require

# Archive-only staging: pass must not masquerade as image proof.
STAGE="$TMP/stage"; mkdir -p "$STAGE"
cp "$IMG/patatas-leaf.jsa" "$IMG/patatas-leaf.jsa.manifest" "$STAGE/"
expect 0 "archive-only staging passes --require" \
  env PATATAS_APPCDS_ENV_FILE="$TMP/cds-on2.env" bash $CDS --verify-dir "$STAGE" --require
grep_out "staging pass says fingerprint NOT checked vs image" 'NOT checked against an image'

# --- 4. Gates flip independently ----------------------------
cat > "$TMP/jlink-on.env" <<EOF
PATATAS_JLINK_TRIM="on"
PATATAS_JLINK_MODULES="java.se,jdk.charsets,jdk.crypto.ec,jdk.management,jdk.unsupported"
PATATAS_JLINK_FORBIDDEN="jdk.jlink,jdk.jshell"
PATATAS_JLINK_COMPRESS=""
PATATAS_JLINK_BASELINE_SHA256="$(printf 'b%.0s' $(seq 64))"
PATATAS_JLINK_SMOKE="leaf+geyser+plugins"
EOF
[ -n "$(PATATAS_APPCDS_ENV_FILE="$TMP/cds-on2.env" bash $CDS --flags 2>/dev/null)" ] \
  && [ -z "$(bash $JLK --modules 2>/dev/null)" ] \
  && ok "appcds on emits flags, jlink (off) still emits no modules" \
  || bad "appcds-on leaked into jlink output"
[ -n "$(PATATAS_JLINK_ENV_FILE="$TMP/jlink-on.env" bash $JLK --modules 2>/dev/null)" ] \
  && [ -z "$(bash $CDS --flags 2>/dev/null)" ] \
  && ok "jlink on emits modules, appcds (off) still emits no flags" \
  || bad "jlink-on leaked into appcds output"
expect 0 "native still ABSENT-ok while other gates on (fixtures)" \
  bash $NAT --verify-dir "$STOCK"

echo "--- $pass passed, $fail failed"
[ "$fail" = 0 ]

#!/usr/bin/env bash
# Mirror tests for scripts/appcds.sh (gate only; trains nothing,
# ships nothing). Fixtures are generated in mktemp and deleted;
# the "valid archive" fixture is a binary blob + manifest, NOT
# a real CDS archive and never claimed as one.
set -uo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
JAR_SHA="$(printf 'a%.0s' $(seq 64))"
JRE_FP="$(printf 'b%.0s' $(seq 64))"

mk_env() { # <file> <appcds> <mode> <archive> <xshare> <jar> <jre> <compact>
  cat > "$1" <<EOF
PATATAS_APPCDS="$2"
PATATAS_APPCDS_MODE="$3"
PATATAS_APPCDS_ARCHIVE="$4"
PATATAS_APPCDS_XSHARE="$5"
PATATAS_APPCDS_JAR_SHA256="$6"
PATATAS_APPCDS_JRE_FINGERPRINT="$7"
PATATAS_APPCDS_COMPACT_HEADERS="$8"
EOF
}
expect() { # <name> <want-exit:0|1> <env-file> <args...>
  local name="$1" want="$2" env="$3"; shift 3
  if PATATAS_APPCDS_ENV_FILE="$env" bash scripts/appcds.sh "$@" >"$TMP/out" 2>&1; then got=0; else got=1; fi
  if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); echo "PASS $name";
  else FAIL=$((FAIL+1)); echo "FAIL $name (want exit $want, got $got)"; sed 's/^/  /' "$TMP/out"; fi
}

OFF="$TMP/off.env";  mk_env "$OFF" off dynamic patatas-leaf.jsa auto "" "" ""
ON="$TMP/on.env";    mk_env "$ON" on dynamic patatas-leaf.jsa auto "$JAR_SHA" "$JRE_FP" on
EMPTY="$TMP/empty";  mkdir -p "$EMPTY"

# --check
expect "off default passes"            0 "$OFF" --check
expect "on pinned passes"              0 "$ON" --check
mk_env "$TMP/e1" on dynamic patatas-leaf.jsa auto "" "" on
expect "on unpinned jar fails"         1 "$TMP/e1" --check
mk_env "$TMP/e2" on dynamic patatas-leaf.jsa auto "$JAR_SHA" "" on
expect "on unpinned JRE fails"         1 "$TMP/e2" --check
mk_env "$TMP/e3" on dynamic patatas-leaf.jsa auto "$JAR_SHA" "$JRE_FP" ""
expect "on no compact state fails"     1 "$TMP/e3" --check
mk_env "$TMP/e4" off dynamic patatas-leaf.jsa on "" "" ""
expect "xshare=on rejected even off"   1 "$TMP/e4" --check
mk_env "$TMP/e5" off static patatas-leaf.jsa auto "" "" ""
expect "static mode rejected"          1 "$TMP/e5" --check
mk_env "$TMP/e6" off dynamic ../evil.jsa auto "" "" ""
expect "archive traversal rejected"    1 "$TMP/e6" --check
mk_env "$TMP/e7" off dynamic archive.bin auto "" "" ""
expect "non-.jsa archive rejected"     1 "$TMP/e7" --check
mk_env "$TMP/e8" maybe dynamic patatas-leaf.jsa auto "" "" ""
expect "bad on/off value rejected"     1 "$TMP/e8" --check

# --plan / --flags
if PATATAS_APPCDS_ENV_FILE="$OFF" bash scripts/appcds.sh --plan >"$TMP/plan" 2>&1 \
   && grep -q 'ArchiveClassesAtExit' "$TMP/plan" && grep -q 'ABSENT' "$TMP/plan" \
   && grep -q 'x86_64 CI' "$TMP/plan"; then
  PASS=$((PASS+1)); echo "PASS plan states training cmd + ABSENT + arch constraint"
else FAIL=$((FAIL+1)); echo "FAIL plan content"; sed 's/^/  /' "$TMP/plan"; fi

out="$(PATATAS_APPCDS_ENV_FILE="$OFF" bash scripts/appcds.sh --flags 2>/dev/null)"
if [ -z "$out" ]; then PASS=$((PASS+1)); echo "PASS flags empty when off";
else FAIL=$((FAIL+1)); echo "FAIL flags not empty when off: $out"; fi
out="$(PATATAS_APPCDS_ENV_FILE="$ON" bash scripts/appcds.sh --flags 2>/dev/null)"
case "$out" in
  *"-XX:SharedArchiveFile=patatas-leaf.jsa -Xshare:auto"*)
    PASS=$((PASS+1)); echo "PASS flags auto-only when on" ;;
  *) FAIL=$((FAIL+1)); echo "FAIL flags when on: $out" ;;
esac

# --verify-dir
expect "missing archive, off, passes as ABSENT" 0 "$OFF" --verify-dir "$EMPTY"
expect "missing archive, --require fails"       1 "$OFF" --verify-dir "$EMPTY" --require
expect "missing archive, on, fails"             1 "$ON" --verify-dir "$EMPTY"
expect "missing verify dir fails"               1 "$OFF" --verify-dir "$TMP/nope"

BAD="$TMP/bad"; mkdir -p "$BAD"
printf '\177ELF' > "$BAD/patatas-leaf.jsa"; head -c 8192 /dev/zero >> "$BAD/patatas-leaf.jsa"
expect "ELF masquerading as .jsa fails even off" 1 "$OFF" --verify-dir "$BAD"

SMALL="$TMP/small"; mkdir -p "$SMALL"; printf 'tiny' > "$SMALL/patatas-leaf.jsa"
expect "tiny placeholder archive fails"          1 "$OFF" --verify-dir "$SMALL"

NOMAN="$TMP/noman"; mkdir -p "$NOMAN"; head -c 8192 /dev/urandom > "$NOMAN/patatas-leaf.jsa"
expect "archive without manifest fails"          1 "$OFF" --verify-dir "$NOMAN"

GOOD="$TMP/good"; mkdir -p "$GOOD/sub"
head -c 8192 /dev/urandom > "$GOOD/patatas-leaf.jsa"
cat > "$GOOD/patatas-leaf.jsa.manifest" <<EOF
jar_sha256=$JAR_SHA
jre_fingerprint=$JRE_FP
compact_headers=on
xshare=auto
EOF
expect "pinned archive+manifest passes (on)"     0 "$ON" --verify-dir "$GOOD" --require

sed -i "s/^jar_sha256=.*/jar_sha256=$(printf 'c%.0s' $(seq 64))/" "$GOOD/patatas-leaf.jsa.manifest"
expect "stale jar pin in manifest fails"         1 "$ON" --verify-dir "$GOOD" --require
sed -i "s/^jar_sha256=.*/jar_sha256=$JAR_SHA/" "$GOOD/patatas-leaf.jsa.manifest"
sed -i "s/^xshare=.*/xshare=on/" "$GOOD/patatas-leaf.jsa.manifest"
expect "manifest xshare=on fails"                1 "$ON" --verify-dir "$GOOD" --require
sed -i "s/^xshare=.*/xshare=auto/" "$GOOD/patatas-leaf.jsa.manifest"
cp "$GOOD/patatas-leaf.jsa" "$GOOD/sub/patatas-leaf.jsa"
expect "duplicate archive fails"                 1 "$ON" --verify-dir "$GOOD" --require
rm "$GOOD/sub/patatas-leaf.jsa"
# Duplicate manifest key: one copy matches the pin, the other does
# not -- ambiguous provenance must fail, not pass on the good copy.
printf 'jar_sha256=%s\n' "$(printf 'c%.0s' $(seq 64))" >> "$GOOD/patatas-leaf.jsa.manifest"
expect "duplicate manifest key fails"            1 "$ON" --verify-dir "$GOOD" --require
# Unknown manifest key: provenance from another scheme, fail loud.
# (Remove the duplicate line first so only the unknown key is wrong.)
sed -i '$d' "$GOOD/patatas-leaf.jsa.manifest"
printf 'evil_key=1\n' >> "$GOOD/patatas-leaf.jsa.manifest"
expect "unknown manifest key fails"              1 "$ON" --verify-dir "$GOOD" --require
sed -i '$d' "$GOOD/patatas-leaf.jsa.manifest"
expect "clean manifest passes again"             0 "$ON" --verify-dir "$GOOD" --require
printf 'jar_sha256 =%s\n' "$JAR_SHA" >> "$GOOD/patatas-leaf.jsa.manifest"
expect "malformed manifest line fails"           1 "$ON" --verify-dir "$GOOD" --require
sed -i '$d' "$GOOD/patatas-leaf.jsa.manifest"
printf 'compact_headers=maybe\n' >> "$GOOD/patatas-leaf.jsa.manifest"
expect "duplicate+bad compact_headers fails"     1 "$ON" --verify-dir "$GOOD" --require
sed -i '$d' "$GOOD/patatas-leaf.jsa.manifest"
expect "manifest clean after malformed cases"    0 "$ON" --verify-dir "$GOOD" --require

echo "---"
echo "test-appcds: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

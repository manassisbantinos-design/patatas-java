#!/usr/bin/env bash
# Fixture tests for scripts/jlink-trim.sh. Fake release files
# only; no real JRE, no downloads.
set -uo pipefail
cd "$(dirname "$0")/.."
S=scripts/jlink-trim.sh
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
expect() { # <label> <want-exit> <cmd...>
  local label="$1" want="$2"; shift 2
  if "$@" >"$TMP/out" 2>&1; then got=0; else got=$?; fi
  if [ "$got" -eq "$want" ]; then pass=$((pass+1)); echo "PASS $label"
  else fail=$((fail+1)); echo "FAIL $label (want $want got $got)"; sed 's/^/    /' "$TMP/out"; fi
}
mk_env() { # <file> <trim> <modules> <compress> <baseline> <smoke>
  cat >"$1" <<EOF
PATATAS_JLINK_TRIM="$2"
PATATAS_JLINK_MODULES="$3"
PATATAS_JLINK_FORBIDDEN="jdk.jlink,jdk.jshell"
PATATAS_JLINK_COMPRESS="$4"
PATATAS_JLINK_BASELINE_SHA256="$5"
PATATAS_JLINK_SMOKE="$6"
EOF
}
GOOD_MODS="java.se,jdk.charsets,jdk.crypto.ec,jdk.localedata,jdk.management,jdk.unsupported,jdk.zipfs"
SHA="$(printf 'a%.0s' $(seq 64))"
mk_env "$TMP/off.env"  off "$GOOD_MODS" "" "" ""
mk_env "$TMP/on.env"   on  "$GOOD_MODS" "" "$SHA" "leaf+geyser+plugins"
mk_env "$TMP/on-unpinned.env" on "$GOOD_MODS" "" "" ""
mk_env "$TMP/on-nosmoke.env"  on "$GOOD_MODS" "" "$SHA" ""
mk_env "$TMP/forbidden.env"   off "$GOOD_MODS,jdk.jlink" "" "" ""
mk_env "$TMP/dup.env"         off "$GOOD_MODS,jdk.unsupported" "" "" ""
mk_env "$TMP/missing-req.env" off "java.se,jdk.charsets" "" "" ""
mk_env "$TMP/badcompress.env" off "$GOOD_MODS" "9" "" ""
mk_env "$TMP/badname.env"     off "$GOOD_MODS,JDK.Bad" "" "" ""
OFF="env PATATAS_JLINK_ENV_FILE=$TMP/off.env bash $S"
ON="env PATATAS_JLINK_ENV_FILE=$TMP/on.env bash $S"

expect "default config check passes (off)" 0 bash $S --check
expect "off check passes" 0 $OFF --check
expect "on pinned+smoke passes" 0 $ON --check
expect "on unpinned fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/on-unpinned.env" bash $S --check
expect "on without smoke fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/on-nosmoke.env" bash $S --check
expect "forbidden in list fails even off" 1 env PATATAS_JLINK_ENV_FILE="$TMP/forbidden.env" bash $S --check
expect "duplicate module fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/dup.env" bash $S --check
expect "missing required jdk module fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/missing-req.env" bash $S --check
expect "bad compress fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/badcompress.env" bash $S --check
expect "malformed module name fails" 1 env PATATAS_JLINK_ENV_FILE="$TMP/badname.env" bash $S --check
expect "plan passes" 0 $OFF --plan

# --modules: empty stdout when off, list when on.
[ -z "$($OFF --modules)" ] && { pass=$((pass+1)); echo "PASS modules empty when off"; } \
  || { fail=$((fail+1)); echo "FAIL modules not empty when off"; }
[ "$($ON --modules)" = "$GOOD_MODS" ] && { pass=$((pass+1)); echo "PASS modules printed when on"; } \
  || { fail=$((fail+1)); echo "FAIL modules wrong when on"; }

# Fake images via release MODULES.
REQ="java.base java.compiler java.desktop java.instrument java.logging java.management java.naming java.net.http java.prefs java.scripting java.sql java.xml jdk.charsets jdk.crypto.ec jdk.localedata jdk.management jdk.unsupported jdk.zipfs"
mkdir -p "$TMP/stock" "$TMP/trimmed" "$TMP/broken" "$TMP/norelease" "$TMP/dupimg"
printf 'MODULES="%s jdk.jlink jdk.jshell"\n' "$REQ" > "$TMP/stock/release"
printf 'MODULES="%s"\n' "$REQ" > "$TMP/trimmed/release"
printf 'MODULES="java.base jdk.unsupported"\n' > "$TMP/broken/release"
printf 'MODULES="%s java.base"\n' "$REQ" > "$TMP/dupimg/release"

expect "stock image passes off as BASELINE" 0 $OFF --verify-dir "$TMP/stock"
expect "stock image fails --require (forbidden present)" 1 $OFF --verify-dir "$TMP/stock" --require
expect "trimmed image passes --require" 0 $OFF --verify-dir "$TMP/trimmed" --require
expect "trimmed image passes when on" 0 $ON --verify-dir "$TMP/trimmed"
expect "stock image fails when on" 1 $ON --verify-dir "$TMP/stock"
expect "missing required modules fail --require" 1 $OFF --verify-dir "$TMP/broken" --require
expect "duplicate in release fails even off" 1 $OFF --verify-dir "$TMP/dupimg"
expect "no release unverifiable-pass when off" 0 $OFF --verify-dir "$TMP/norelease"
expect "no release fails --require" 1 $OFF --verify-dir "$TMP/norelease" --require
mkdir -p "$TMP/nozipfs"
printf 'MODULES="%s"\n' "${REQ% jdk.zipfs}" > "$TMP/nozipfs/release"
expect "image missing jdk.zipfs fails --require" 1 $OFF --verify-dir "$TMP/nozipfs" --require
expect "missing dir fails" 1 $OFF --verify-dir "$TMP/nope"

echo "RESULT $pass passed, $fail failed"
[ "$fail" -eq 0 ]

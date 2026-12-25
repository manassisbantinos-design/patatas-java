#!/usr/bin/env bash
# Phone prep: turn a downloaded Patatas Java CI artifact into an
# app-compatible JRE archive + marker, ready for the PatatasMC swap test.
#
# Usage:
#   phone-prep.sh <artifact.zip|artifact.tar.xz|extracted-dir> [out-dir]
#
# Output (default out-dir: ./phone-prep-out):
#   patatas-jre25-android-arm64.tar.xz   (name matches the app's cached
#       archive filter: contains arm64 + jre25 + .tar.xz, Installer.kt
#       cachedJavaArchive legacy path)
#   patatas-jre25-android-arm64.tar.xz.sha256
#   marker.txt  content for filesDir/.../jre25/.patatasmc-java
#       format: 25|<archive-name>|<size>|<sha256>  (Installer.kt ensureJava)
#   PHONE-CHECKLIST.txt  copy of the swap/A-B steps
#
# Gates (hard fail, nothing packaged):
#   - verify-jre-artifact.sh PASS (AArch64 + bionic, no glibc)
#   - app-required files: bin/java, lib/server/libjvm.so,
#     lib/libjava.so, lib/libjli.so (lib/jli/libjli.so accepted)
# libc++_shared.so is NOT required in the JRE: the app bundles it in
# jniLibs and passes it to libjvmlauncher (ServerEngine.buildJavaRoutes).
set -euo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "$0")" && pwd)"

SRC="${1:?usage: phone-prep.sh <artifact.zip|tar.xz|dir> [out-dir]}"
OUT="${2:-phone-prep-out}"
[ -f "$SRC" ] && SRC="$(cd "$(dirname "$SRC")" && pwd)/$(basename "$SRC")"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# --- unpack -------------------------------------------------------------------
ROOT="$WORK/root"; mkdir -p "$ROOT"
if [ -d "$SRC" ]; then
  cp -a "$SRC"/. "$ROOT"/
elif [ -f "$SRC" ]; then
  case "$SRC" in
    *.zip)          (cd "$ROOT" && unzip -q "$SRC") ;;
    *.tar.xz|*.txz) tar -xJf "$SRC" -C "$ROOT" ;;
    *.tar.gz|*.tgz) tar -xzf "$SRC" -C "$ROOT" ;;
    *.tar)          tar -xf  "$SRC" -C "$ROOT" ;;
    *) echo "FAIL unknown artifact type: $SRC" >&2; exit 1 ;;
  esac
  # CI zip may wrap a tar.xz inside: unwrap one level.
  inner="$(find "$ROOT" -maxdepth 3 -name '*.tar.xz' | head -1)"
  if [ -n "$inner" ] && [ ! -e "$ROOT/bin/java" ]; then
    mkdir -p "$WORK/inner" && tar -xJf "$inner" -C "$WORK/inner"
    rm -rf "$ROOT"; mv "$WORK/inner" "$ROOT"
  fi
else
  echo "FAIL not found: $SRC" >&2; exit 1
fi

# --- find JRE root (same shapes Installer.findJava accepts) -------------------
JRE=""
for cand in "$ROOT" "$ROOT/jre" "$ROOT"/*/; do
  cand="${cand%/}"
  if [ -f "$cand/bin/java" ]; then JRE="$cand"; break; fi
done
[ -n "$JRE" ] || { echo "FAIL bin/java not found under $SRC" >&2; exit 1; }
echo "INFO jre root: $JRE"

# --- gate 1: static artifact verify -------------------------------------------
"$HERE/verify-jre-artifact.sh" "$JRE" | tee "$OUT/verify.log"
grep -q '^RESULT PASS' "$OUT/verify.log" || { echo "FAIL verify-jre-artifact" >&2; exit 1; }

# --- gate 2: app-required files ------------------------------------------------
missing=0
for rel in bin/java lib/server/libjvm.so lib/libjava.so; do
  [ -s "$JRE/$rel" ] || { echo "FAIL app-required missing: $rel" >&2; missing=1; }
done
if [ ! -s "$JRE/lib/libjli.so" ] && [ ! -s "$JRE/lib/jli/libjli.so" ] && [ ! -s "$JRE/lib/aarch64/jli/libjli.so" ]; then
  echo "FAIL app-required missing: lib/libjli.so (or lib/jli/libjli.so, lib/aarch64/jli/libjli.so)" >&2; missing=1
fi
[ "$missing" -eq 0 ] || exit 1
echo "PASS app-required files present (bin/java, libjvm, libjava, libjli)"

# --- package app-compatible archive --------------------------------------------
# Archive root IS the JRE root (bin/java, lib/...), matching
# Installer.ensureJava: it extracts the cached archive directly into
# Paths.runtimeDir(...)=filesDir/patatasmc/jre25 and then takes the
# bin/java fast path. A wrapping jre25/ folder would nest the runtime
# at jre25/jre25/bin/java and split it from the marker location.
STAGE="$WORK/stage"; mkdir -p "$STAGE"
cp -a "$JRE"/. "$STAGE"/
chmod +x "$STAGE/bin/"* 2>/dev/null || true
ARCHIVE="patatas-jre25-android-arm64.tar.xz"
tar -C "$STAGE" -cJf "$OUT/$ARCHIVE" .
(cd "$OUT" && sha256sum "$ARCHIVE" | tee "$ARCHIVE.sha256")
SIZE="$(stat -c %s "$OUT/$ARCHIVE")"
SHA="$(awk '{print $1}' "$OUT/$ARCHIVE.sha256")"
printf '25|%s|%s|%s\n' "$ARCHIVE" "$SIZE" "$SHA" > "$OUT/marker.txt"
echo "INFO archive: $OUT/$ARCHIVE ($SIZE bytes)"
echo "INFO marker:  $(cat "$OUT/marker.txt")"
cat > "$OUT/PHONE-CHECKLIST.txt" <<'EOF'
1. Stop server, rename filesDir/patatasmc/jre25 -> jre25-stock (rollback),
   never clear app data. Keep the stock archive in downloads/ untouched.
2. Put patatas-jre25-android-arm64.tar.xz in filesDir/patatasmc/downloads/
   and marker.txt content in filesDir/patatasmc/jre25/.patatasmc-java
   (runtime root, next to where bin/ will extract -- NOT jre25/jre25/).
   Archive root is the JRE root: extraction into jre25/ yields
   jre25/bin/java. Or pre-extract it there yourself, same layout.
3. Delete CDS archive before A/B. Start: expect Using cached Java 25
   (no download), or cached-archive extraction with no network.
4. A/B 3 runs median vs Done 81.9s/TPS20/335MB; gain only >=5% boot or >=20MB RAM.
5. Any fail: stop, delete/rename test jre25, rename jre25-stock back,
   restore stock marker/archive selection, confirm Done/TPS20.
EOF
echo "RESULT PASS phone-prep (next: docs/PHONE-PREP.md swap + A/B)"

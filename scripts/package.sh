#!/usr/bin/env bash
# Package runtime tar.xz + sha256. Usage: package.sh <jre-dir> <version>
# Deterministic tar (sorted names, zero owner/mtime) so the same JRE
# tree always hashes identically -- the app verifies this sha256, and
# a rebuild that changes the hash without changing content breaks
# resumable-download/cache trust. Version is validated because it
# lands in the output path: "../x" must never escape out/.
set -euo pipefail
JRE="${1:?usage: package.sh <jre-dir> <version>}"; VER="${2:?version}"
case "$VER" in
  *[!A-Za-z0-9._-]*|.*|*..*)
    echo "package.sh: bad version '$VER' (allowed: A-Za-z0-9._-, no leading dot, no ..)" >&2
    exit 1 ;;
esac
[ -d "$JRE" ] || { echo "package.sh: not a directory: $JRE" >&2; exit 1; }
[ -e "$JRE/bin/java" ] || [ -L "$JRE/bin/java" ] || { echo "package.sh: $JRE/bin/java missing -- not a JRE tree" >&2; exit 1; }
mkdir -p out
OUT="out/patatas-java-${VER}-android-arm64.tar.xz"
# Atomic: build to .part in the same dir, rename only when complete.
# A killed tar must never leave a partial artifact that looks final
# (or a stale .sha256 from the previous build beside a new tar).
TMP="$OUT.part.$$"
trap 'rm -f "$TMP" "$TMP.sha256"' EXIT
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 \
  -C "$(dirname "$JRE")" -cJf "$TMP" "$(basename "$JRE")"
# Hash the final name so `sha256sum -c` works after the rename.
( cd out && sha256sum "$(basename "$TMP")" ) \
  | sed "s|$(basename "$TMP")|$(basename "$OUT")|" > "$TMP.sha256"
mv -f "$TMP" "$OUT"
mv -f "$TMP.sha256" "$OUT.sha256"
trap - EXIT
cat "$OUT.sha256"
ls -lh "$OUT"

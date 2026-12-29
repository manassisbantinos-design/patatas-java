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
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 \
  -C "$(dirname "$JRE")" -cJf "$OUT" "$(basename "$JRE")"
sha256sum "$OUT" | tee "$OUT.sha256"
ls -lh "$OUT"

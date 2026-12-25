#!/usr/bin/env bash
# Package runtime tar.xz + sha256. Usage: package.sh <jre-dir> <version>
set -euo pipefail
JRE="${1:?usage: package.sh <jre-dir> <version>}"; VER="${2:?version}"
mkdir -p out
OUT="out/patatas-java-${VER}-android-arm64.tar.xz"
tar -C "$(dirname "$JRE")" -cJf "$OUT" "$(basename "$JRE")"
sha256sum "$OUT" | tee "$OUT.sha256"
ls -lh "$OUT"

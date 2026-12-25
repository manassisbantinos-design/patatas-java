#!/usr/bin/env bash
# Strip a built JRE image to server-only runtime. Usage: strip-runtime.sh <jre-dir>
set -euo pipefail
JRE="${1:?usage: strip-runtime.sh <jre-dir>}"
[ -d "$JRE/lib" ] || { echo "not a JRE dir: $JRE"; exit 1; }
# Headless Minecraft server needs no desktop/debug tools. Keep bin/java,
# lib/server/libjvm.so, lib/libjava.so, lib/libjli.so, modules (lib/modules).
rm -rf "$JRE/bin/javac" "$JRE/bin/javadoc" "$JRE/bin/jshell" \
       "$JRE/lib/src.zip" "$JRE/include" "$JRE/man" 2>/dev/null || true
find "$JRE" -name '*.diz' -delete 2>/dev/null || true
echo "Stripped $JRE"; du -sh "$JRE"

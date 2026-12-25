#!/usr/bin/env bash
# Verify a runtime dir has pieces PatatasMC launcher needs.
set -euo pipefail
JRE="${1:?usage: verify.sh <jre-dir>}"
fail=0
for f in bin/java lib/server/libjvm.so lib/libjava.so; do
  if [ -s "$JRE/$f" ]; then echo "OK $f"; else echo "MISSING $f"; fail=1; fi
done
# libc++_shared.so is NOT in upstream tarball (2026-12-24 phone bug);
# app bundles it in jniLibs. Warn, do not fail.
[ -s "$JRE/lib/libc++_shared.so" ] && echo "OK libc++_shared" \
  || echo "WARN no libc++_shared.so (app must bundle it)"
file "$JRE/bin/java" 2>/dev/null || true
exit "$fail"

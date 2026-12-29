# Phone prep — Patatas Java artifact swap test

State 2026-12-25: CI #15 green, artifact
`patatas-java-jre25-aarch64-unmodified` (36.6 MB) on GitHub only,
not yet downloaded/verified locally, not phone-tested. No publish,
no app download switch. Baseline (Huawei P Smart S, Kirin 710,
Leaf 26.1.2, stock Android OpenJDK 25): Done 81.9 s, TPS 20.0,
idle Server RAM 335 MB, free ~1061 MB, 39 °C.

## 1. Download + prep (PC/VM, browser download by parent/Manassis)
1. GitHub → manassisbantinos-design/patatas-java → Actions run #15
   → artifact `patatas-java-jre25-aarch64-unmodified` (zip).
2. `scripts/phone-prep.sh <artifact.zip> phone-prep-out`
   Gates: verify-jre-artifact PASS (bin/java + libjvm/libjava/libjli
   + every shipped .so AArch64, bionic /system/bin/linker64, no glibc
   DT_NEEDED anywhere, release JAVA_VERSION 25 line / OS_ARCH aarch64)
   + app files bin/java, lib/server/libjvm.so, lib/libjava.so,
   lib/libjli.so.
   Output: `patatas-jre25-android-arm64.tar.xz` + .sha256 +
   marker.txt (`25|name|size|sha256`). Archive root IS the JRE root
   (bin/, lib/ at top): Installer extracts a cached archive directly
   into filesDir/patatasmc/jre25, so extraction yields jre25/bin/java
   (fast path) and the marker sits beside bin/ at the runtime root.
   No wrapping jre25/ folder (that nested to jre25/jre25/bin/java).
   libc++_shared.so not needed in JRE — app bundles it in jniLibs.
3. Any FAIL = stop, do not swap. Record verify.log numbers.

## 2. Swap on phone (test build only, reversible)
App cache logic (Installer.ensureJava): valid cached JRE in
filesDir/patatasmc/jre25 is used as-is, no download. So:
1. Stop server. Backup: rename app data `jre25` → `jre25-stock`
   and downloads marker/archive kept untouched (rollback = rename back).
   No root/file-manager access to filesDir on stock Huawei →
   use a test APK build that points ensureJava at the prepared
   archive, OR adb run-as (debug build). Do NOT clear app data
   (world/plugins/downloads live there).
2. Place prepared archive in downloads/, marker content into
   `jre25/.patatasmc-java` (runtime root). Either pre-extract the
   archive into jre25/ (root layout -> jre25/bin/java) or leave jre25/
   with only the marker: ensureJava then finds the marker-validated
   archive in downloads/, extracts it with no network, and logs the
   cached-archive line. Pre-extracted logs "Using cached Java 25
   (no download)".
3. Delete CDS archive for Leaf/Java25 (cds/ folder) — CDS key
   does not include JRE identity; stale archive only falls back
   (-Xshare:auto) but pollutes boot A/B. Cold vs warm separate.

## 3. A/B (docs/BENCHMARK.md protocol, 3 runs median)
Same world copy/plugins/heap, charging, screen off:
- Stock Java vs Patatas Java, Leaf 26.1.2.
- Boot Done s, idle Server RAM after 5 min, TPS/MSPT, temp.
- Geyser ready line, outside Java join smoke, 1 h screen-off soak.
Pass: Done ≤ baseline, TPS ≥ 19.8, idle RAM not worse,
no crash/OOM. Gain claim only if median beats baseline ≥5%
(boot) or ≥20 MB (RAM); else "works, no proven gain yet".
Rollback on any fail: rename jre25-stock back, restart, confirm
Done/TPS 20 — stock remains default until Manassis approves switch.

## Honest limits
Unmodified upstream recipe build: expected delta vs stock
Android OpenJDK ≈ 0 until strip/patches/CDS land. This test
proves OUR pipeline boots on phone, not a speed win.

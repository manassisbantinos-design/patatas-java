# Patatas Java — own native Android ARM64 Java runtime

Status as of 2026-12-26 22:44 EET: **not proven usable/stable,
no proven gain (~65% usable / ~35% stable estimate, unchanged).**
CI #26 green at `d8f765e5508c` (docs commit; JRE + log artifacts
live); CI #25 green at `17e0693ce88d` before that (completed
2026-12-26 15:45:43Z, artifacts live until 2027-03-26).
CI #24 green at `cbdcf5a` before that; CI #21–#26 consecutive success.
Further fixes staged locally, unpushed (incl. the 2026-12-26
21:44 batch), are not in CI #26 and are CI/phone-unverified.
License blocker: only `LICENSE-NOTE.md`, no NOTICE/full
GPL-2.0+CE text yet — Manassis must choose the licence for our
scripts/docs (plus copyright holder/year) before any publish.
Paired Patatas Leaf head `b8e62a5d2781` has CI #38 green;
CI #37 green at `313bfbe4a74a` before that.
Nothing published, PatatasMC app unchanged (0.3.3 staged,
phone-unverified).
**No publish without Manassis approval.** Usable gate:
docs/USABLE-JAVA-GATE.md; phone swap: docs/PHONE-PREP.md.

## Goal
A simple, better, new Patatas-branded Java runtime for Android ARM64 (bionic),
optimised for Minecraft servers (Leaf/Paper) on phones: small, fast start,
low RAM, ARMv8-A instructions, no glibc/proot/Termux emulation.

## Honest feasibility

| Base | Android build exists? | Verdict |
|---|---|---|
| Amazon Corretto 21/25 ARM64 | No. Linux glibc 2.17+ / Alpine musl only | Source is OpenJDK + Amazon patches (GPL-2.0+CE). Porting = apply Android/bionic patches to Corretto tree. Doable, hard. |
| GraalVM ARM64 | No Android JVM. Native Image targets Linux/macOS/Windows ARM64 glibc | Native Image cannot run Leaf: dynamic plugin jars, reflection, classloaders. Graal compiler as JIT inside HotSpot (JVMCI) is possible in theory, huge work, unclear gain on phone. Not first step. |
| OpenJDK mobile / PojavLauncher-Amethyst Android OpenJDK | Yes, working today in PatatasMC (Java 21/25 ARM64 bionic HotSpot C2) | Correct base. "Own Patatas Java" = fork this lineage, own patches/branding/builds, not write a JVM from zero. |

Writing a new JVM from scratch: years, not realistic. Forking OpenJDK Android
port and improving it: realistic.

## What "ours, better, simple, new" can really mean
1. Own reproducible build pipeline (CI) for Java 21 + 25, ARM64 only.
2. Strip for server use: no AWT/Swing/desktop, no javac/javadoc/debug tools
   in runtime image (jlink-style), headless only. Smaller download/RAM.
3. Phone patches: java.io.tmpdir default, SystemReport/getFileStore guard,
   locale `en_` floodgate warning, DNS/resolv.conf, timezone, file locks.
4. ARMv8 tuning baked in: `-march=armv8-a+crc` baseline, `+crypto`
   only after CPU features are confirmed on the lowest target phone
   (docs/ARM-FLAGS.md), optional armv8.2 build later; C2 flags,
   G1GC defaults sized for 1-4GB heap, string dedup, compact headers if
   available in that JDK, CDS/AppCDS archive for Leaf classes = faster start.
5. Version string clean GA-like (`25.0.x` not `-internal`) so Paper/Leaf
   does not reject it; keep honest vendor `PatatasMC`.
6. Bundle libc++_shared correctly (bug found 2026-12-24), test on Android 10+.

Hoped-for gain vs current Android OpenJDK (unmeasured estimate,
not a proven claim): mainly size/start/RAM and fewer warnings,
maybe 5-15% TPS from tuning/CDS. Not 2x. CPU is the limit.
No A/B or phone measurement exists yet.

## Source / toolchain
- Base fork (2026-12-25): FCL/Zalith Android-OpenJDK-Build recipe
  (AngelAuraMC mirror, fcl/BUILD_JRE_25 @ f20acbd3). Graal/Corretto
  go INTO this fork as cherry-picks/experiment, not as replacement
  base. Queue + A/B protocol: docs/PATCH-CHERRYPICK-QUEUE.md
  (Corretto/Dragonwell/Kona/BiSheng, licence-gated; Graal compiler
  = exp/graal-jvmci branch, JVMCI, RAM-gated).
- Host: Linux x86_64, boot JDK 21/25, Android NDK (pinned version the
  mobile port expects — wrong NDK = compile errors), clang cross
  aarch64-linux-android, freetype/cups stubs headless.
- Build: OpenJDK `configure --openjdk-target=aarch64-linux-android
  --with-jvm-variants=server --enable-headless-only` + make images,
  then strip/jlink runtime, tar.xz + sha256, GitHub Actions release.
- Test: PatatasMC app as harness, Leaf 1.21.11 + 26.1.2, Done/TPS/MSPT,
  Geyser, plugins, 1h thermal, RAM RSS, start time vs current runtime.

## Time estimate (one agent + Manassis phone tests)
- Prototype build reproducing current runtime from source: 2-5 days of
  sessions (NDK/patch version matching is the swamp).
- Stripped server-only image + phone patches + clean version: +2-4 days.
- CDS archive + ARM tuning + benchmark vs current: +2-3 days.
- CI releases, signing, update channel in app: +1-2 days.
- Total usable Patatas Java v0.1: about 1-2 weeks of focused sessions.
  Polished/maintained (security updates each quarter): ongoing.
- Graal JIT or Corretto-tree port instead of OpenJDK-mobile base:
  add weeks, no clear gain. Not recommended.

## First prototype steps
1. Pin exact current runtime source/commit used by app; reproduce build in CI.
2. Build unmodified, swap URL in test build, confirm Leaf Done on phone.
3. Strip modules, measure size/start/RSS before/after.
4. Phone patches (tmpdir, SystemReport, version string, libc++ bundle).
5. CDS + flags benchmark, keep only wins.
6. Release Patatas Java 21/25 tarballs + sha256; app downloads ours.

## Risks
- NDK/OpenJDK patch drift each Java update; quarterly security rebuilds.
- Play Store targetSdk/W^X: runtime must load via jniLibs/launcher route
  already used by app, not exec downloaded bin/java.
- Trademark: call it Patatas Java, not Corretto/Graal/Java SE certified.
  No TCK claim.

## Batch update 2026-12-25 (boost priority)
- CI workflow completed dispatch-only: pinned recipe input, NDK/boot-JDK
  print, Android ARM64 build, tar/file verify, sha256, artifact only.
- Superseded same day: repo created, CI green (#15/#18, historical;
  CI #20 failed at the verify gate — see Status above for current
  heads/CI), artifact on GitHub. Next (per Status
  above, not this historical note): CI #25 for head
  `17e0693ce88d` is green (2026-12-26 15:45:43Z); then
  browser-download artifact,
  verify/phone-prep gate, record exact NDK rNN from CI log,
  phone swap Leaf Done/TPS.

## Batch update 2026-12-25 (local advance, still no build/publish)
- `scripts/strip-runtime.sh` is now real: dry-run by default
  (`--apply` deletes), server-only strip list with sizes/total,
  `--aggressive` desktop/sound/debug profile (breaks AWT/ImageIO
  plugins — phone-test first), `--keep-keytool`/`--no-jfr`,
  optional NDK `llvm-strip --strip-debug`, safety refusals and
  post-strip checks. Honest limit: file removal only; module
  removal is build-time jlink (patch 0006). Tested on a fake JRE
  tree only — not yet on a real built image.
- `scripts/benchmark-jre.sh` added: boot-to-Done, server Done
  seconds, peak/idle RSS from /proc, raw TPS console reply
  (`unparsed` rather than invented), CSV output, `--dry-run` plan.
  Phone/adb harness is an explicit TODO placeholder; phone numbers
  still come from the PatatasMC app log (docs/BENCHMARK.md).
  Tested with a fake java only.
- `docs/ARM-FLAGS.md`: validated flags only, with the on-device
  PrintFlagsFinal/start/cpuinfo check per flag. `-XX:+UseNeon`
  does not exist and is called out; `-march=armv8-a+crc` baseline,
  `+crypto` gated on confirmed CPU features.
- `patches/README.md`: concrete queue 0001–0009 with target tree
  (recipe vs OpenJDK source vs Leaf fork vs packaging), acceptance
  test and risk per patch. No patch files yet.
- Superseded: CI green then, artifact GitHub-only (see Status
  above for current heads/CI). Blockers now: green CI -> signed-in artifact
  download -> verify gate -> reversible phone swap/A-B. Nothing
  published, app unchanged, no publish without Manassis approval.

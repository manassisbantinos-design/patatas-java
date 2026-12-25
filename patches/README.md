# Patatas Java patch queue (concrete, 2026-12-25)

No patch files exist yet, on purpose: step 0 is reproducing the
unmodified pinned build in CI (docs/BUILDING.md). Every patch below
is applied one at a time on top of that green baseline, tested on
phone via the PatatasMC harness (Leaf Done/TPS/RSS), and kept only
if it wins or fixes a named bug. "Target tree" matters: the recipe
repo (AngelAuraMC/angelauramc-openjdk-build @ fcl/BUILD_JRE_25,
commit in config/versions.env) clones and patches OpenJDK itself,
so some items are recipe changes, some are OpenJDK-source patches
the recipe must carry, and some are not Java patches at all.

| # | File (planned) | Target tree | Change | Acceptance test | Risk |
|---|---|---|---|---|---|
| 0001 | `0001-version-vendor.patch` | Recipe configure args first; OpenJDK source only if args are not enough | Clean GA-like version (`25.0.x`, no `-internal` Paper/Leaf rejection), vendor `PatatasMC`. Honest: no Corretto/Graal/Java SE certified claim, no TCK claim | `java -version` output recorded; Leaf boots without version warning | Low. Trademark wording must stay honest |
| 0002 | `0002-tmpdir.patch` | Prefer app-side `-Djava.io.tmpdir=<app dir>`; JDK patch only if that proves insufficient | Android has no `/tmp`; ImageIO/Geyser NoSuchFileException seen 2026-12-24 | Plugin using ImageIO temp files works; no tmpdir errors in log | Low; may be closed as "app-side, no patch" |
| 0003 | — not a Java patch | Patatas Leaf fork | `SystemReport.getFileStore` stack spam is Paper/Leaf code, not JDK. Guarding it belongs in the Leaf fork, not here. JDK-side only if a bionic FileStore bug is proven with a stack trace | No repeated stack spam in Leaf log on Android | Misplacing this in the JDK would be wasted work; tracked here so it is not lost |
| 0004 | `0004-locale-dns-tz.patch` | OpenJDK source (bionic platform code), via recipe | Locale `en_` floodgate warning, DNS/resolv.conf behaviour, timezone defaults on bionic | No locale warning at boot; plugin DNS lookup + correct local time in log timestamps | Medium: platform code, easy to break name resolution; test online + offline |
| 0005 | `0005-armv8-baseline.patch` | Recipe: OpenJDK configure extra C/C++ flags | `-march=armv8-a+crc` baseline (docs/ARM-FLAGS.md; `+crypto` only after /proc/cpuinfo confirms aes/sha on lowest target; no `-XX:+UseNeon`, that flag does not exist) | Boots on Kirin 710 phone; benchmark-jre.sh boot/RSS/TPS vs baseline, 3 runs median | Medium: wrong `-march` = SIGILL on older cores; baseline is deliberately conservative |
| 0006 | `0006-jlink-module-list.patch` | Recipe jlink/image step | Real module removal at build time (server module set: java.se + jdk.unsupported + crypto/ec + management etc., exact list from `java --list-modules` on baseline + plugin needs). scripts/strip-runtime.sh only removes files; this is what actually shrinks lib/modules | Stripped image boots Leaf + Geyser + test plugins; size before/after recorded; aggressive strip profile re-tested | Medium-high: a missing module breaks plugins at runtime, not build time; keep module list generous first |
| 0007 | `0007-cds-archive.patch` | Recipe packaging (+ app if archive must be generated per-device) | CDS/AppCDS archive for Leaf classes for faster start; ship `classes.jsa` matched to the exact build | Cold boot_s with archive < without (benchmark-jre.sh), no CDS mismatch warnings | Medium: archive is build/arch specific; stale archive must fail soft (`-Xshare:auto`), never block boot |
| 0008 | — packaging, not a patch | Recipe packaging + app jniLibs | Bundle `lib++_shared.so` correctly (2026-12-24 phone bug: not in upstream tarball; app bundles it today). Decide one owner: runtime tarball or app, not both/neither | Fresh install boots Leaf with no UnsatisfiedLinkError; verify.sh WARN gone or documented as app-owned | Low, but a silent owner change breaks installs; coordinate with app |
| 0009 | `0009-g1-phone-defaults.patch` | Recipe: default JVM args file / launcher defaults, only flags validated per docs/ARM-FLAGS.md | G1GC + MaxGCPauseMillis + string dedup defaults sized for 1–4 GB heap | Each flag passes PrintFlagsFinal + `-version` start check on device; TPS/MSPT/RSS A/B vs stock defaults | Low-medium: a bad default hurts every user; app must still be able to override |

Order: 0001 → 0008 (packaging correctness) → 0002/0004 (phone
bugs) → 0006 (size) → 0005/0009/0007 (speed, benchmark-gated).
0003 lives in the Leaf fork queue.

Rules: one patch per CI build; patch files carry a header with
upstream commit they apply to, why, and the phone test result;
a patch that cannot be rebased onto the next quarterly OpenJDK
security update gets dropped or rewritten, not force-applied.

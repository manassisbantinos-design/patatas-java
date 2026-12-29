# Roadmap

- [x] Plan/feasibility (README.md, 2026-12-24)
- [x] Scaffold repo: config pin, scripts, patches list, docs
- [x] Pin upstream branch/commit: fcl/BUILD_JRE_25 @ f20acbd3
      (config/versions.env; eva branch kept for reference only)
- [x] CI workflow draft: dispatch-only, artifact only, no publish
      (.github/workflows/build.yml — needs repo + approval to run)
- [x] strip-runtime.sh real strip list/logic, dry-run default,
      aggressive profile, safety gates (2026-12-25; fake-tree
      tested, NOT yet run on a real built image)
- [x] benchmark-jre.sh boot/RSS/TPS + CSV, dry-run plan
      (2026-12-25; fake-java tested, phone harness = TODO)
- [x] ab-strip-gc.sh strip variants x GC presets A/B, median
      verdict, dynamic heap, smoke+optional server (2026-12-25;
      desktop-tested, phone A/B pending)
- [x] gc-ab.sh tick-shaped GC A/B (serial/parallel/G1 pause
      variants/compact/ZGC, interleaved, load gate, ZGC pause
      parsing; desktop smoke only, phone A/B pending)
- [x] ARM flags doc: validated flags only, no UseNeon, per-flag
      on-device validation procedure (docs/ARM-FLAGS.md)
- [x] Concrete patch queue 0001–0009 with target tree, acceptance
      test, risk (patches/README.md; no patch files yet)
- [x] GitHub repo manassisbantinos-design/patatas-java + pushes
- [x] CI reproduce unmodified JRE25 aarch64: #15 green 24m08s,
      #18 green 26m13s, artifact 36.6 MB (GitHub-only)
- [ ] Download artifact (browser) -> phone-prep/verify gate PASS
- [ ] Record exact NDK rNN + boot JDK from CI log into
      config/versions.env (workflow comment: r28, confirm first)
- [ ] Phone test unmodified runtime in PatatasMC (Leaf Done/TPS/RSS
      vs docs/BENCHMARK.md baseline: Done 81.9s, TPS 20.0, 335MB)
- [ ] Strip server-only runtime on the real image, measure
      size/start/RSS before/after (default profile, then aggressive)
- [ ] Phone patches in queue order (0001 version/vendor, 0008
      libc++ packaging, 0002 tmpdir, 0004 locale/DNS/tz)
- [ ] jlink module list (0006), ARMv8 baseline (0005), G1 defaults
      (0009), CDS archive (0007) — benchmark-gated, keep only wins
- [ ] Release tarballs + sha256, app download switch (needs approval)
- [ ] Quarterly security rebuilds

Estimate: prototype 2-5 days sessions, usable v0.1 1-2 weeks.
Gain estimate: mainly size/start/RAM, TPS +0–15%, not 2x.
- [ ] Graal/Corretto route recorded in docs/GRAAL-CORRETTO-ARM.md:
      OpenJDK fork first, Corretto patches cherry-picked with A/B,
      Graal JIT dropped on phone (RAM/port cost), Native Image
      incompatible with dynamic plugins. No branding/TCK claims.

- [x] Base fork decided: FCL/Zalith Android-OpenJDK-Build recipe;
      Corretto/Dragonwell/Kona/BiSheng cherry-pick queue C1-C5 +
      A/B protocol + Graal exp/graal-jvmci RAM-gated branch plan
      (docs/PATCH-CHERRYPICK-QUEUE.md, 2026-12-25; plan only)
- [ ] After green baseline + phone test: C5/C1 cherry-picks, one
      per CI build, keep only A/B wins
- [x] Phone prep pack: scripts/phone-prep.sh (artifact zip/tar/dir
      -> verify gate + app-required files -> app-compatible
      patatas-jre25-android-arm64.tar.xz + sha256 + marker) +
      docs/PHONE-PREP.md swap/rollback/A-B vs baseline
      (2026-12-25; negative-control tested x86/glibc FAIL,
      real artifact download + phone swap still pending)
- [x] jlink module-trim gate (0006): config/jlink-trim.env
      default off, generous java.se+jdk.* list, forbidden
      tooling modules, scripts/jlink-trim.sh
      --check/--plan/--modules/--verify-dir, 23 fixture tests
      (2026-12-29; gate only, no trimmed image built/shipped,
      flip needs baseline pin + Leaf/Geyser/plugin smoke + A/B)
- [x] ARM-flags inject gate hardened (2026-12-29): recipe
      pre-scan now rejects -march armv8.1+/armv9/native,
      +lse/+crypto/+sve-class extensions, UseLSE/UseSVE and
      -mcpu in ANY recipe script before wiring any of them
      (was: +crypto/armv9/native/+sve passed, earlier scripts
      wired before a later failure); scripts/test-arm-flags.sh
      18 fixture checks, CI gate step runs it. Baseline still
      exactly -moutline-atomics, nothing new shipped.
      Follow-up same day: pre-scan scope now matches the "ANY
      recipe script" claim — it covers every *.sh under the
      recipe dir, not only configure-bearing scripts, so a
      helper exporting CFLAGS="-march=armv8.2-a" (forwarded
      via $CFLAGS) is rejected before wiring; wiring still
      targets only --with-extra-cflags scripts. 20 fixture
      checks; local upstream-build copy still wires clean.
      Unpushed at time of writing, CI/phone-unverified.
- [x] Gate interaction audit (2026-12-29): AppCDS verify now
      checks fingerprint vs actual lib/modules (jlink trim /
      rebuild stales archive, was silently passing);
      scripts/test-gates-integration.sh proves default-off =
      stock for native+AppCDS+jlink together (42 checks);
      CI runs all gate checks/tests pre-build + verify-dir
      on artifact. Still all off, nothing shipped.

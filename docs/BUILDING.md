# Building Patatas Java (prototype)

Status 2026-12-25: pins corrected, no build yet, nothing published.
App 0.3.2 unchanged.

## Pinned upstream (correction)
- Repo: AngelAuraMC/angelauramc-openjdk-build
- Proven JRE25 recipe: branch `fcl/BUILD_JRE_25`,
  commit `f20acbd396601f88510ed98b7ac165c4e8c50730` — the commit that
  produced the live `download_jre25` release assets (successful CI run
  credited to FCL). Earlier pin `eva/buildjre-17-21-25@196da32d` is
  kept in config for reference only; do not build JRE25 from it.
- Boot JDK: none to install. Recipe `ci_build_global.sh` ->
  `get_boot_jdk.sh` self-downloads **Oracle JDK 24.0.2 linux-x64**.
  Adding actions/setup-java fights its toolchain management.
- NDK: recipe self-downloads the NDK zip from dl.google.com in
  `ci_build_global.sh` at the pinned commit. Exact rNN string is in
  that script; CI first step greps/prints it, then record it in
  `config/versions.env`. Pinning the commit pins the NDK.
- Build entry (aarch64): `bash ci_build_arch_aarch64.sh` in the
  reference checkout. Output: `jre25-<target>-<date>-release.tar.xz`.

## Reproduce unmodified — CI (recommended, exact commands)
```yaml
# in a GitHub repo we control, workflow_dispatch only, no release step
steps:
  - uses: actions/checkout@v4
    with:
      repository: AngelAuraMC/angelauramc-openjdk-build
      ref: f20acbd396601f88510ed98b7ac165c4e8c50730
      path: reference-build
  - name: Print pinned NDK + boot JDK from recipe
    working-directory: reference-build
    run: grep -RInE 'android-ndk|dl.google.com|jdk-24' ci_build_global.sh get_boot_jdk.sh || true
  - name: Build OpenJDK 25 aarch64 (unmodified)
    working-directory: reference-build
    run: bash ci_build_arch_aarch64.sh
  - uses: actions/upload-artifact@v4
    with:
      name: patatas-java-jre25-aarch64-unmodified
      path: reference-build/jre25-*.tar.xz
```
Draft of this lives in `.github/workflows/build.yml` (dispatch only,
artifact only, no publish). Needs a GitHub repo + Manassis approval
before anything is pushed/run there.

## Reproduce unmodified — local (normal x86_64 machine)
```bash
git clone https://github.com/AngelAuraMC/angelauramc-openjdk-build.git reference-build
cd reference-build
git checkout f20acbd396601f88510ed98b7ac165c4e8c50730
grep -RInE 'android-ndk|dl.google.com|jdk-24' ci_build_global.sh get_boot_jdk.sh
bash ci_build_arch_aarch64.sh   # downloads boot JDK 24.0.2 + NDK itself
ls jre25-*.tar.xz && sha256sum jre25-*.tar.xz
```
Expect hours + GBs, apt build deps installed by the recipe.

## Why not built in this VM (blockers, verified 2026-12-25)
- No `java`/`javac` on PATH at all (not JDK 17 — none).
- ~8 GB RAM total, most already used; 4 cores. OpenJDK cross-build
  + NDK/boot-JDK downloads is CI-sized work.
- Muse direct-network restrictions (other_tcp) + execution-risk
  check on upstream scripts: upstream build scripts are read as text
  only here, not cloned/run.
- Therefore: CI reproduction is the next concrete step, then swap
  runtime in a test PatatasMC build, Leaf Done/TPS on phone, then
  strip/patches/CDS. Estimates: CI reproduce 1 session once repo
  exists; usable Patatas Java v0.1 1–2 weeks sessions; gain mainly
  size/start/RAM, TPS +0–15% estimate.

## Batch update 2026-12-25 — local tooling ready, CI is next

Done locally (no workflow edit, nothing published):
- `scripts/strip-runtime.sh`: dry-run default, `--apply`,
  `--aggressive`, `--keep-keytool`, `--no-jfr`, `--strip-elf`
  (NDK llvm-strip, --strip-debug). Fake-tree tested only.
- `scripts/benchmark-jre.sh`: boot/RSS/TPS + CSV, `--dry-run`.
  Fake-java tested only; phone harness still TODO.
- `docs/ARM-FLAGS.md` + concrete patch queue in `patches/README.md`.

Next CI steps, in order (each needs the previous green):
1. Manassis approves creating a GitHub repo and pushing this
   scaffold (workflow included as-is; it is dispatch-only and
   uploads an artifact, it does not publish a release).
2. Manually dispatch `build.yml` with the default pinned
   `recipe_ref` (f20acbd396601f88510ed98b7ac165c4e8c50730).
3. From the "Print pinned NDK + boot JDK" step output, record the
   exact NDK rNN in `config/versions.env` (replace
   `self-downloaded-by-pinned-recipe-print-in-ci`).
4. Download the artifact, verify tarball + sha256, run
   `scripts/verify.sh` and `scripts/strip-runtime.sh` (dry-run)
   on the extracted image; record sizes.
5. Swap the unmodified runtime into a test PatatasMC build;
   phone test Leaf Done/TPS/RSS vs docs/BENCHMARK.md baseline.
6. Only then: strip `--apply` profile A/B, patches 0001/0008,
   ARM-flag validation on device (docs/ARM-FLAGS.md procedure),
   benchmark-jre.sh runs for every kept change.

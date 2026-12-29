# ARMv8.2-A + LSE atomics audit — `-march` for Patatas Java

Date: 2026-12-28. Status: **audit + safe baseline recommendation.
No workflow/build change made, no gain claimed.** Companion:
`docs/ARM-FLAGS.md` (updated with the outline-atomics baseline),
decision fixture `config/arm-variants.env.example`, and a pure
cpuinfo-feature classifier `scripts/arm-variant.py` with fixtures
in `scripts/fixtures/` (not wired into the build).

## Verdict in one line

HotSpot already auto-detects LSE at runtime (`UseLSE` from
`HWCAP_ATOMICS`) for JIT-generated code, so newer phones get LSE
atomics in Java code **without** any `-march` change; baking
`-march=armv8.2-a` (or `+lse`) into the native build would instead
let the C++ compiler emit LSE/other v8.2 instructions anywhere in
libjvm, which **SIGILL-crashes ARMv8.0 phones — including the
Kirin 710 Honor 8X test device itself**. Keep one baseline build
(`armv8-a`, outline atomics); a separate v8.2 artifact variant is
only worth it after a benchmark shows the native-code share
matters and the app can select per-device with a safe fallback.

## Facts

- **LSE is ARMv8.1-A**, not v8.2 (v8.2 adds FP16, dot-product is
  v8.2 optional / v8.4 mandatory, etc.). `-march=armv8.2-a` pulls
  in a bundle of extensions beyond LSE; each one is a separate
  SIGILL risk on older cores. If a variant is ever built, name
  the exact extensions (`armv8.1-a` / `armv8-a+lse+...`), not a
  blanket v8.2.
- **HotSpot runtime detection:** aarch64 `VM_Version` reads the
  auxv hwcap; if `HWCAP_ATOMICS` is set and `UseLSE` is at its
  default, it enables `UseLSE`, and the JIT/interpreter stubs emit
  LSE CAS/ldadd instructions; otherwise they emit the classic
  ldxr/stxr loops. Sources:
  https://mail.openjdk.org/pipermail/hotspot-compiler-dev/2016-February/021543.html ,
  https://cr.openjdk.org/~enevill/8150394/webrev.1/src/cpu/aarch64/vm/vm_version_aarch64.cpp.cdiff.html
  Corollary: **never force `-XX:+UseLSE`** in app JVM flags. On a
  CPU without LSE, behaviour is version-dependent (old HotSpot:
  warning but instructions still emitted = crash risk; newer:
  warning and flag reset). Detection already does the right
  thing; forcing can only break it. Same rule as AES/SHA/CRC
  intrinsics in `ARM-FLAGS.md`.
- **Kirin 710 = Cortex-A73 + Cortex-A53 = ARMv8.0-A**: no LSE.
  The project's own test phone is exactly the device a v8.2
  `-march` build would crash on, likely before `main` (static
  initializers / early libjvm code paths are compiled native
  code too). Any single-artifact v8.2 build fails the project's
  own phone gate by construction.
- **Native C++ atomics are the only part `-march` changes.**
  HotSpot's own C++ uses `std::atomic`/compiler atomics in
  places; with `-march=armv8-a` + **outline atomics**
  (`-moutline-atomics`, clang/gcc), the compiler emits calls to
  `__aarch64_ldadd*` helpers that dispatch at runtime between
  LSE and ldxr/stxr based on hwcap — LSE where present, safe
  fallback where not, in one binary. This is the standard
  Android/Linux aarch64 approach. Whether the pinned NDK clang
  already defaults to outline atomics for the recipe's target
  must be verified in the build log / by inspecting an object
  for `__aarch64_` atomic helpers; do not assume.
- What `-march=armv8.2-a` would additionally buy beyond LSE:
  compiler freedom to use v8.1/v8.2 instructions in libjvm and
  class-library natives (e.g. FP16, RAS, newer load/store
  forms). Minecraft server hot paths are JIT-compiled Java, not
  libjvm C++; the native share is GC/runtime helpers, already
  hand-tuned assembly in HotSpot. Expected TPS effect: small,
  unmeasured, possibly zero. No number is claimed.

## Current build state (updated 2026-12-29)

- `-moutline-atomics` is now **wired**: `config/arm-flags.env`
  (single source, strict allowlist in `scripts/arm-flags.sh
  --check`), checked by `scripts/build.sh`, and injected by CI
  (`.github/workflows/build.yml`) into the pinned recipe script
  passing `--with-extra-cflags` to configure, grep-verified,
  fail-loud if the recipe shape changes or already carries
  armv8.1+/+lse/UseLSE/-mcpu. No `-march` bump is wired:
  `+crc` still awaits a real Honor 8X cpuinfo capture.
  No CI run / device boot with this wiring yet — helpers in
  `libjvm.so` and UseLSE state remain to be observed (CI verify
  step now reports helper symbols, warn-only).
- `ARM-FLAGS.md` baseline proposal is `-march=armv8-a+crc`, with
  `+crc` still to confirm via `/proc/cpuinfo` Features on the
  lowest target phone, and an optional later `armv8.2-a` variant.
  This audit narrows that: add explicit `-moutline-atomics`,
  and gate any variant as below.

## Safe implementation (recommended, in order)

1. **Baseline (single artifact, all phones):**
   `-march=armv8-a+crc -moutline-atomics` (drop `+crc` if the
   lowest target lacks `crc32` in cpuinfo). JIT LSE via HotSpot
   detection; native atomics via outline dispatch. No app-side
   CPU check needed, no second download.
2. **Verify on device:** `grep Features /proc/cpuinfo` (expect
   no `atomics` on Kirin 710; `atomics` present on v8.1+ phones),
   and `java -XX:+PrintFlagsFinal -version | grep UseLSE` on
   both classes of phone (false on Kirin 710, true where hwcap
   advertises atomics). Record in `docs/BENCHMARK.md`.
3. **Variant artifact only if** a same-phone A/B (baseline vs
   v8.1/v8.2 build on an LSE phone) shows ≥2% MSPT or ≥5%
   native-heavy benchmark win. Then: app selects variant by
   cpuinfo `atomics` feature (classifier:
   `scripts/arm-variant.py`), baseline is always the fallback on
   unknown/missing data, variant failure to start falls back to
   baseline, and both artifacts are CI-built from the same
   recipe with only the march flags differing. Cost accepted
   knowingly: double CI time, double download/storage options,
   double phone-test matrix.
4. **Never:** single v8.2 artifact, `-XX:+UseLSE` forced in
   flags, or `-mcpu=native`-style flags in CI (runner CPU ≠
   phone CPU).

## Gate checklist

- [ ] cpuinfo Features captured from Honor 8X (Kirin 710) and at
      least one LSE phone; `UseLSE` flag state recorded for both.
- [ ] Build log/object inspection confirms outline-atomics
      helpers in baseline build (or flag added and rebuilt).
- [ ] Baseline artifact boots Leaf on Honor 8X (existing phone
      gate) — this is also the SIGILL regression test.
- [ ] Only then, optional variant A/B per step 3 above.

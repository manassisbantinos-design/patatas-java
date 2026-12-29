# ARM flags — validated only (2026-12-25)

Rule for this file: a flag is listed as usable only if it is a real
HotSpot/clang flag for JDK 21/25 aarch64, and every flag still has to
pass the on-device check below before it ships in a default. Anything
not checked on the actual runtime is marked UNVERIFIED. No flag here
has been run on a Patatas Java build yet, because no build exists yet.

Explicitly NOT a flag: `-XX:+UseNeon`. HotSpot has no such option;
ASIMD/NEON is mandatory in ARMv8-A and HotSpot's aarch64 port uses it
based on runtime CPU feature detection, not a user switch. Passing
`-XX:+UseNeon` would abort startup with "Unrecognized VM option".
Same caution for invented intrinsic switches: do not hand-set AES/SHA/
CRC intrinsic flags — HotSpot detects CPU features itself at startup
(and a wrong forced intrinsic on a CPU without the extension is a
SIGILL risk). Let detection do it; verify, don't force.

## Validation procedure (run on the phone runtime, per flag)

```bash
# 1. Does this exact build know the flag, and what is its default?
java -XX:+PrintFlagsFinal -version 2>&1 | grep -iE 'UseG1GC|UseStringDeduplication|UseCompressedOops|UseCompactObjectHeaders|AlwaysPreTouch'
# 2. Does it start with the flag set? ("Unrecognized VM option" = reject)
java -XX:+UseStringDeduplication -version
# 3. CPU features actually present on this phone:
grep -m1 Features /proc/cpuinfo   # look for: asimd crc32 aes pmull sha1 sha2
```

A flag that fails step 1/2 on the shipped build is dropped, not
worked around. Record the output in docs/BENCHMARK.md when first run.

## JVM flags proposed as Patatas defaults (all real HotSpot flags)

| Flag | Why | Status |
|---|---|---|
| `-XX:+UseG1GC` | Server GC; already the default for heaps ≥ ~1 GB class machines, set explicitly so small-heap runs don't fall back to Serial | Real flag; default-on is build/heap dependent — verify step 1 |
| `-XX:MaxGCPauseMillis=100` | Phone tick budget is 50 ms; 100 is a starting point to benchmark, not a proven optimum | Real flag; value UNVERIFIED, benchmark 50/100/200 |
| `-XX:+UseStringDeduplication` | G1-only; Minecraft holds many duplicate strings (names, NBT keys); trades CPU for heap | Real flag (requires G1); gain UNVERIFIED on Leaf |
| `-Xms` low, `-Xmx` = app slider (app sets size) | App deliberately starts Xms low (ram/4, capped) so Android is not forced to keep max heap resident; benchmark scripts use `-Xms`=`-Xmx` only for controlled A/B | Standard; size is an app/user choice, not baked in |
| `-XX:+AlwaysPreTouch` | Touch heap pages at startup: faster first minutes, slower boot, higher early RSS. A/B it, don't assume | Real flag; tradeoff UNVERIFIED |
| `-XX:+UseCompressedOops`; `-XX:+UseCompressedClassPointers` only below JDK 25 | 32-bit oops/class pointers under 32 GB heap; expected default-on. On 25 CCP is deprecated (warning every boot, verified Temurin 25) and implied — app passes it only when javaVersion < 25 | Real flags; verify defaults, keep the version gate |
| `-XX:+UseCompactObjectHeaders` (JDK 25+ only) | Smaller object headers = less heap. Absent on 21 (unrecognized = boot abort), experimental in 24 (JEP 450, needs `-XX:+UnlockExperimentalVMOptions`), product flag default-off in 25 (verified Temurin 25 x86_64). App gates on javaVersion >= 25; `gc-flags.sh` g1-compact now fails rather than silently emitting plain G1 when COH is rejected | UNVERIFIED on the Android ARM64 build; gate on step 1/2 there |
| `-Djava.awt.headless=true` | Server-only; avoids AWT display probing | Standard system property; app may already set it |

Deliberately not proposed: `-XX:TieredStopAtLevel=1` (fast boot,
permanently slower server — wrong trade for a long-running Leaf),
`-XX:+UseNUMA` (no NUMA topology on a phone SoC), huge-pages flags
(Android does not offer them to apps in this form), `-Xshare:off`
(CDS is a win we want; see patch 0007).

## Compiler flags (build time, NDK clang)

Baseline proposal:

```
-march=armv8-a+crc -moutline-atomics
```

Wired since 2026-12-29: `-moutline-atomics` only, via
`config/arm-flags.env` + `scripts/arm-flags.sh` (sourced/checked by
`scripts/build.sh`; CI injects it into the pinned recipe script
that passes `--with-extra-cflags` to configure, grep-verified, and
fails loud if the recipe shape changes; the dangerous-flag
pre-scan covers every `*.sh` in the recipe dir, including
helper/global scripts that only export `CFLAGS`, plus the added
lines of every `*.diff`/`*.patch` there (a patch can add a
beyond-ARMv8.0 flag to a makefile/.m4; removed/context lines are
ignored, so a patch removing one is not blocked), while wiring
targets only the configure-bearing scripts). `-march=armv8-a+crc` is
NOT wired yet: `+crc` still needs a real Honor 8X cpuinfo capture
(the fixture is representative, not a capture), so the recipe
default target arch is untouched. CI also reports (warn-only)
whether `__aarch64_cas*`/`ldadd*` outline helpers are present in
the built `libjvm.so`; absence would still be Kirin-710-safe
(plain ldxr/stxr), just without native LSE benefit — not yet
observed, no CI run with the wiring at time of writing.

- `-moutline-atomics` (added 2026-12-28, see
  `docs/LSE-ARMV82-AUDIT.md`): native C++ atomics dispatch at
  runtime between LSE (ARMv8.1+) and ldxr/stxr, one binary for
  all phones. HotSpot JIT code already gets LSE via runtime
  `UseLSE` detection from `HWCAP_ATOMICS` — never force
  `-XX:+UseLSE` (crash risk on ARMv8.0, e.g. Kirin 710), and
  never bake `-march=armv8.2-a`/`+lse` into the single artifact:
  the compiler may emit those instructions anywhere in libjvm,
  SIGILL on ARMv8.0 phones including the Honor 8X test device.
  Verify the pinned NDK clang actually emits outline-atomics
  helpers in the baseline build; do not assume the default.

- `armv8-a` is the safe floor: Cortex-A53/A73 (Kirin 710 class) and
  everything newer implement it; ASIMD/NEON included by definition.
- `+crc` adds CRC32 instructions; present on A53/A73-class cores, but
  still confirm `crc32` in /proc/cpuinfo Features on the test phone
  before baking it in.
- `+crypto` (AES/SHA instructions) is NOT in the baseline: it is an
  optional extension on ARMv8.0 cores, so it only goes in after
  `aes pmull sha1 sha2` are confirmed on the lowest target phone —
  otherwise native code compiled with it can SIGILL there. HotSpot's
  own AES/SHA intrinsics already switch on runtime detection, so the
  compiler flag is not needed for JIT crypto speed.
- `-mtune=` left at generic: big.LITTLE mixes (A73+A53) make a single
  tune target a guess; benchmark before choosing.
- Optional later build: LSE/v8.1+ variant artifact for newer
  phones, only if benchmarks show a real gain (gate in
  `docs/LSE-ARMV82-AUDIT.md`: ≥2% MSPT or ≥5% native benchmark,
  per-device selection by cpuinfo `atomics`, baseline fallback).
  LSE is ARMv8.1, not v8.2; name exact extensions, not blanket
  `armv8.2-a`. One baseline build first.

Expected gain from all of the above vs stock Android OpenJDK:
mainly size/start/RAM; TPS +0–15% is an estimate, not a measurement.
CPU is the limit on Kirin 710-class hardware.

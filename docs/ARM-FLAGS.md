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
| `-Xms` = `-Xmx` (app sets size) | Avoid heap resize pauses; benchmark script already does this | Standard; size is an app/user choice, not baked in |
| `-XX:+AlwaysPreTouch` | Touch heap pages at startup: faster first minutes, slower boot, higher early RSS. A/B it, don't assume | Real flag; tradeoff UNVERIFIED |
| `-XX:+UseCompressedOops` `-XX:+UseCompressedClassPointers` | 32-bit oops/class pointers under 32 GB heap; expected default-on | Real flags; verify defaults, probably no change needed |
| `-XX:+UseCompactObjectHeaders` | Smaller object headers = less heap. Experimental in JDK 24 (JEP 450, needs `-XX:+UnlockExperimentalVMOptions` there); production status in the exact 25 build must be checked, not assumed | UNVERIFIED for our build; gate on step 1/2, ship only if it starts clean |
| `-Djava.awt.headless=true` | Server-only; avoids AWT display probing | Standard system property; app may already set it |

Deliberately not proposed: `-XX:TieredStopAtLevel=1` (fast boot,
permanently slower server — wrong trade for a long-running Leaf),
`-XX:+UseNUMA` (no NUMA topology on a phone SoC), huge-pages flags
(Android does not offer them to apps in this form), `-Xshare:off`
(CDS is a win we want; see patch 0007).

## Compiler flags (build time, NDK clang)

Baseline proposal, passed via OpenJDK configure extra C/C++ flags in
the recipe patch (patches/README.md 0005), not by editing generated
files:

```
-march=armv8-a+crc
```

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
- Optional later build: `armv8.2-a` variant for newer phones, only
  if benchmarks show a real gain and the app can pick per-device.
  One baseline build first.

Expected gain from all of the above vs stock Android OpenJDK:
mainly size/start/RAM; TPS +0–15% is an estimate, not a measurement.
CPU is the limit on Kirin 710-class hardware.

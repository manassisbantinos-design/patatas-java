# Graal JVMCI experiment — plan + RAM gate (2026-12-25)

Status: **plan only. No Graal build exists, nothing published.**
Experiment branch `exp/graal-jvmci` only; never blocks Patatas
Java v0.1, never mainline until every gate below passes on the
Kirin 710 phone. Background: docs/GRAAL-CORRETTO-ARM.md,
docs/PATCH-CHERRYPICK-QUEUE.md, docs/BENCHMARK.md.

## What this is / is not
- IS: Graal compiler as JIT on HotSpot via JVMCI
  (`-XX:+UnlockExperimentalVMOptions -XX:+EnableJVMCI
  -XX:+UseJVMCICompiler`), dynamic Leaf + user plugins keep
  working in principle.
- IS NOT: Graal Native Image. Closed-world AOT breaks dynamic
  plugin loading/reflection — rejected for PatatasMC Leaf.
- No Graal/Corretto branding, no TCK claims, whatever happens.
- Licence: Graal Community GPL-2.0+CE; record source repo,
  commit and licence in every patch header before applying.

## Why RAM is the whole question
Baseline (2026-12-25, Kirin 710, 4 GB, Leaf 26.1.2, stock
Android OpenJDK 25): Done 81.9 s, TPS 20.0, idle Server RAM
335 MB, system free ~1061 MB.
Graal compiler itself: est. 200–500 MB RAM (Linux server
figures; Android bionic aarch64 unmeasured — no build exists).
On a 4 GB phone that can erase the entire free-RAM headroom and
cause OOM kills / GC thrash that cost more TPS than the better
codegen gains. Expected outcome is gate failure; the experiment
exists to prove it with numbers, not vibes.

## Hard gates (all must pass, Kirin 710, BENCHMARK.md protocol)
Same world copy, same plugins, charging, screen off, 3 runs
each, median reported. A/B = stock Patatas Java (C2) vs same
build + Graal JVMCI, identical heap flags otherwise.

1. **RAM gate (kill gate):** idle RSS after 5 min with Graal
   ≤ baseline idle RSS + 150 MB, AND peak RSS during load
   scenario ≤ baseline peak + 200 MB, AND system free RAM
   never below 400 MB. Any breach → branch dropped.
2. **TPS/MSPT gate:** load scenario (1 player fly 500 blocks
   new chunks, 50 villagers, redstone clock) MSPT median
   improves ≥5% vs C2, TPS ≥ baseline − 0.2. <5% = noise,
   not worth compiler RAM → dropped.
3. **Warmup gate:** process start → Done not slower than
   baseline +10%, and time-to-peak-TPS (spark, first 5 min)
   not worse than C2. Kids' servers restart often; a compiler
   that needs 10 min warmup loses.
4. **Soak gate:** 1 h screen-off, wake lock held, no OOM kill,
   no JVMCI/Graal crash, battery temp ≤ baseline +3 °C.
5. **Compatibility gate:** Leaf + Geyser/Floodgate + Chunky
   load, world/player data hash unchanged after load-save
   round-trip, Bedrock join works. Any plugin break → dropped
   (or flag stays default-off experiment forever).

## Build steps, in order (each step can kill the branch)
1. Green baseline CI + phone swap test first (prerequisite;
   Java CI was still failing 2026-12-25 — bzlib/getifaddrs/
   dlvsym fixes in flight). No Graal work before baseline.
2. JVMCI in Android HotSpot: check recipe configure flags,
   verify on device `java -XX:+PrintFlagsFinal | grep JVMCI`.
   If JVMCI cannot be enabled in the bionic build without a
   HotSpot platform port → record cost, stop, revisit only
   if upstream OpenJDK Mobile lands it.
3. Graal compiler jars on bionic aarch64: compiler is mostly
   Java + some native libs; today Linux glibc aarch64 only.
   Port cost unknown, weeks estimate. Native libs each need
   bionic builds (glibc .so does not load on Android).
4. First boot smoke on VM/desktop ARM if available, then
   phone: measure idle RSS before any TPS claim.
5. Full A/B per gates above. Publish numbers in this file
   either way (pass or fail), then decide.

## RAM mitigations to try before declaring failure
Only if step 4 shows RSS within ~2× of the gate:
- Cap compiler threads (`-Dgraal.CompilerThreads=2`) — Kirin
  710 has 8 cores but compiler threads compete with tick.
- Limit Graal to hot methods only / raise compile thresholds
  so compiler heap stays small on a small server.
- Smaller server heap is NOT a mitigation: trading world heap
  for compiler heap just moves the OOM.
- CDS archive still applies; measure cold vs warm separately.

## Fallback if gate fails (expected)
Graal stays desktop/Xeon-hosting only. Phone keeps C2 + CDS +
G1 tuning (docs/GC-TUNING.md) + cherry-pick queue C1–C5.
Result recorded here with the measured numbers; branch deleted
or left clearly marked dead. No silent retry without new
evidence (e.g. upstream Android Graal build, 8 GB+ target).

## Gate script
`scripts/graal-gate.sh` (terminal): `--check-jvmci --java <java>`
probes JVMCI flags; full gate mode takes 3-run median inputs and
exits 0 PASS / 1 FAIL / 2 INCOMPLETE. `--self-test` verified
2026-12-25 (pass sample + RAM-fail sample). Local Temurin 25
x86_64: EnableJVMCI/UseJVMCICompiler flags exist and start —
proves nothing about Android bionic or Graal compiler jars.

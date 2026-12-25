# Cherry-pick queue: Corretto / Dragonwell / Kona / BiSheng (2026-12-25)

Base fork (decision, Manassis 2026-12-25): **FCL/Zalith
Android-OpenJDK-Build recipe** — the Chinese FCL-Team/ZalithLauncher
recipe family that already produces working JRE 25 aarch64 Android
bionic builds. Our pin: AngelAuraMC mirror, branch `fcl/BUILD_JRE_25`
@ `f20acbd3` (config/versions.env). Graal/Corretto do **not** replace
this base; their useful pieces go **into** this fork as cherry-picked
patches, one at a time, A/B-gated. No ready-made Corretto/GraalVM/
Dragonwell/Kona/BiSheng Android-bionic JVM exists (all Linux
glibc/musl ARM64); only their source patches are candidates.

Licence caution: FCL/Zalith recipe repos carry no LICENSE file for
the scripts — do not copy script text verbatim into our repo without
checking; OpenJDK itself is GPL-2.0+Classpath Exception. Same rule
per cherry-pick below: record source repo, commit, licence in the
patch header before applying.

## A/B protocol (applies to every row)

1. Baseline first: unmodified pinned build green in CI + phone
   numbers (Leaf Done s, TPS/MSPT, idle/peak RSS, boot_s) via
   scripts/benchmark-jre.sh + docs/BENCHMARK.md protocol
   (baseline: Done 81.9s, TPS 20.0, idle 335MB, Kirin 710).
2. One patch per CI build. 3 runs, median. Keep only if: TPS/MSPT
   or boot or RSS improves beyond run-to-run noise (treat <2% as
   noise), no new warnings/crashes, Leaf+Geyser+test plugins boot.
3. Record result in patch header + this file (kept/dropped + why).
4. A patch that cannot rebase onto the next quarterly OpenJDK
   security update is dropped/rewritten, not force-applied.

## Queue

| # | Source | Licence | Candidate area | Why it might help phone Leaf | Risk / gate |
|---|---|---|---|---|---|
| C1 | Amazon Corretto (corretto-25) | GPL-2.0+CE | Graviton/aarch64 perf patches, G1GC tuning, startup/CDS fixes | Platform-neutral HotSpot improvements already proven on ARM servers | Must apply to our OpenJDK 25 base; skip AWS-specific/logging patches |
| C2 | Alibaba Dragonwell | GPL-2.0 (+CE per repo) | G1GC pause/startup patches, class-data sharing, aarch64 vectorisation | Startup + GC pauses are our visible costs (81.9s Done) | dragonwell25 repo exists (GPL-2.0); use 25 line only, 21-and-older patches need port check |
| C3 | Tencent Kona | **Other/NOASSERTION on GitHub — verify before copying any code** | Container/footprint, GC tuning, startup | Small footprint ideas for 4GB phones | Licence gate first; ideas-only until licence confirmed compatible |
| C4 | Huawei BiSheng | Check per-repo licence before copying | Kunpeng AArch64 vectorisation, ZGC aarch64 work | ARM instruction wins if they transfer to Kirin-class cores | Kunpeng ≠ Kirin; SIGILL/perf regression risk — A/B on lowest target phone mandatory |
| C5 | OpenJDK upstream (jdk25u) | GPL-2.0+CE | aarch64 intrinsics, compact headers, string dedup improvements not yet in recipe base | Free wins, easiest rebase | Only what recipe base lacks; don't fork away from upstream |

Order: C5/C1 first (cleanest licence + rebase), then C2, C4, C3 last
(licence). Expected total gain estimate: TPS +0–5%, boot/RSS small —
not 2x. CPU on phone is the limit.

## Graal compiler experiment branch (not mainline)

Manassis wants Graal inside the fork. Honest plan: experiment
branch only, RAM-gated, never blocks Patatas Java v0.1.

- Branch: `exp/graal-jvmci` off the FCL/Zalith-based fork.
- What it is: Graal compiler as JIT on HotSpot via JVMCI
  (`-XX:+UnlockExperimentalVMOptions -XX:+EnableJVMCI
  -XX:+UseJVMCICompiler`), **not** Native Image (closed-world,
  breaks dynamic plugins — rejected for Leaf).
- Blockers to solve in order:
  1. JVMCI enabled in our Android HotSpot build (configure flags in
     recipe; check `java -XX:+PrintFlagsFinal` on device).
  2. Graal compiler jars built for / running on Android bionic
     aarch64 (today: Linux glibc aarch64 only; compiler is Java
     code + native libs — port cost unknown, weeks estimate).
  3. **RAM gate:** Graal compiler itself est. 200–500MB. Gate:
     total idle RSS with Graal JIT ≤ baseline +150MB and TPS/MSPT
     A/B win ≥5% median on Kirin 710, else branch is dropped and
     result recorded here. On a 4GB phone the compiler RAM likely
     eats the win — that is the expected outcome, test proves it.
  4. Warmup gate: time-to-peak-TPS must not regress boot/Done
     beyond noise; kids' servers restart often.
- Fallback if gate fails: Graal stays desktop/Xeon-hosting only;
  phone keeps C2 + CDS + G1 tuning (docs/GC-TUNING.md).
- No Graal branding/TCK claims whatever the outcome.

Status: plan only. No Graal build exists, nothing faked, nothing
published. Next real step remains: green baseline CI + phone swap
test, then C5/C1 cherry-picks.


## Refinement 2026-12-25 (Batch J): how candidates are found/scored

Concrete sources, in order:
1. **Corretto 25** (`corretto/corretto-25`, GPL-2.0, develop tracks
   jdk25u): diff its `develop` against the matching jdk25u tag.
   Corretto's own patch list is mostly vendor metadata + backports
   already upstream — expect a short candidate list. Take only:
   aarch64/HotSpot perf, G1GC, CDS/startup. Skip: vendor strings,
   cacerts, AWS logging/monitoring, x86-only, macOS/Windows.
2. **Dragonwell 25** (`dragonwell-project/dragonwell25`, GPL-2.0):
   diff against jdk25u. Standard Edition only; Extended Edition
   cloud features are not in the public repo / not for phones.
   Take only: G1GC pause, CDS/startup, aarch64 intrinsics that do
   not assume server cores (SVE width, many-core GC threads).
   Skip: JFR/cloud diagnostics, crypto provider (Tongsuo), x86.
3. Kona/BiSheng stay ideas-only until licence verified (C3/C4).

Scoring per candidate (record in patch header, keep ≥6/10):
- Applies clean to jdk25u base: +3 (context-only fix +1, rewrite 0)
- Touches Leaf hot path (GC pause, class loading, aarch64 codegen,
  string/array intrinsics): +3; cold path: +0
- No new native deps / no glibc-only syscalls (bionic-safe): +2
- Small (<300 lines) and upstreamable-shaped: +2; >1000 lines: −3
- Needs server-class CPU features (SVE, >8 GC threads assumed): −4
- Changes default behaviour for all users: −2 unless flag-gated

Patch header template (mandatory, in patches/README.md queue order
after 0009, numbering C1/C2 series as 0010+):
```
Source: corretto-25 | dragonwell25 @ <commit>
Licence: GPL-2.0+CE (verified <date>)
Upstream issue/PR: <link or none>
Score: n/10 (breakdown)
A/B: baseline Done/TPS/RSS vs patched, 3 runs median, Kirin 710
Verdict: kept | dropped + why
```
One candidate per CI build, same A/B protocol above. Expected
honest outcome: most Corretto/Dragonwell deltas are already in
jdk25u or server-shaped; a kept patch is a bonus, not the plan.
Plan remains baseline green → 0001-0009 → then C1/C2 candidates.

Scoring script: `scripts/corretto-score.sh [--base <jdk25u>] <patch>`
implements the rubric above (keep >=6/10), `--self-test` included.
Heuristic path/keyword scans; A/B gate unchanged.

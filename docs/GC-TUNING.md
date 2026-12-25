# JVM GC tuning — phone Leaf server (2026-12-25)

GC tuning is not a mod and not a Leaf patch: it is JVM flags in
Patatas Java defaults + PatatasMC app launch args, chosen by A/B
benchmark on the actual phone (Kirin 710, 4 GB, heap ~1–2 GB).
App 0.3.2 already ships AppCDS + G1 periodic GC defaults; this
file is the tuning queue on top of that. Every flag must pass
the validation procedure in ARM-FLAGS.md on the shipped build.

## Candidates (all real HotSpot flags, values UNVERIFIED)

| Flag / set | Why | Risk / note |
|---|---|---|
| `-XX:+UseG1GC` explicit | Avoid Serial fallback on small heap | Verify default first |
| `-XX:MaxGCPauseMillis=50/100/200` A/B | Tick budget 50 ms; too low = more GC CPU | Pick by MSPT p95, not average TPS |
| `-XX:+UseStringDeduplication` | Duplicate strings in NBT/names | CPU trade, G1 only |
| `-XX:G1PeriodicGCInterval=120000` (already in app) | Return idle heap to Android | Watch wakeups/battery |
| `-XX:+UseCompactObjectHeaders` | Smaller headers = less heap | Gate on JDK 25 build support check |
| `-Xms=-Xmx` sized by app | No heap resize pauses | Size is user/app choice |
| ZGC (`-XX:+UseZGC`) A/B only | Sub-ms pauses in theory | Higher CPU/RAM overhead; on 4 GB phone likely loses to G1 — measure, don't assume. Honor server ZGC test was boot-unverified |
| Shenandoah | Not in stock OpenJDK Android builds | Skip unless build proves otherwise |

## Flag validation script

`scripts/gc-flags.sh --java <java> [--preset g1|g1-compact|zgc]
[--pause-ms 50|100|200]` probes each candidate flag with
`java <flag> -version`, then the combined set, and prints only
flags that start on that exact build (rejections on stderr).
Feed the output to `scripts/benchmark-jre.sh ... -- <flags>` for
the A/B below. Validating startup is not evidence of gain.

Local check 2026-12-25 (desktop Temurin 25.0.5.1 x86_64, NOT the
phone/ARM build): all three presets start, including
`-XX:+UseCompactObjectHeaders` without experimental unlock
(product flag in 25, default off); `UseG1GC`/`UseCompressedOops`
already ergonomic-on, `MaxGCPauseMillis` default 200,
`G1PeriodicGCInterval` default 0. `-XX:+UseCompressedClassPointers`
starts but is deprecated in 25 — do not ship it.
`-XX:+UseNeon` confirmed unrecognized. Re-run on the Android
ARM64 runtime before any default changes.

Strip check same day (copy of that JDK, 303 MB): default
`strip-runtime.sh --apply` → 240 MB (~63.9 MB reclaimable),
`java -version` and headless `BufferedImage` OK.
`--aggressive --no-jfr` → 235 MB, java starts but
`BufferedImage` throws `UnsatisfiedLinkError: no awt` — exactly
the documented plugin breakage, so aggressive stays opt-in.

## A/B protocol
Same world copy, same view/simulation distance, 3 runs each,
median: boot Done s, idle RSS after GC, TPS/MSPT avg+p95 with
chunk-gen load (Chunky radius run), GC pause total from
`-Xlog:gc*` if logging cost is acceptable. Keep a flag only if
MSPT p95 or idle RSS improves without TPS loss. Record results
in docs/BENCHMARK.md; estimates until then: TPS +0–5%,
pause spikes down, no 2x claims.

## One-command A/B: scripts/ab-strip-gc.sh (2026-12-25)

`scripts/ab-strip-gc.sh --jre <jre> [--variants stock,strip]
[--presets baseline,g1,g1-compact,zgc] [--runs 3]
[--xmx 700M|dynamic] [--jar <server.jar> --workdir <copy>]`
copies the JRE per variant (source never mutated), strips the
copies, probes GC flags per variant via gc-flags.sh, runs a
precompiled smoke workload (alloc churn + duplicate strings +
headless BufferedImage) N times per combo, and prints median
wall/RSS/size with a >=5%-or-noise verdict vs stock+baseline.
With `--jar` it also drives benchmark-jre.sh per combo.
`--xmx dynamic` = all MemAvailable at invocation (max dynamic,
re-measured each run; heap is fixed once the JVM starts).
Default OUT is under cwd, not /tmp (variant copies are JRE-sized;
small tmpfs fills mid-copy — the script checks free space first).

Local check 2026-12-25 (desktop Temurin 25.0.5.1 x86_64, VM RAM
starved, NOT phone evidence): stock 304 MB, strip 241 MB smoke
OK, strip-aggressive 235 MB smoke FAILED on BufferedImage
(no awt, exactly the documented breakage). Smoke timings were
noise-dominated on the loaded VM — no gain claimed. Phone/Kirin
710 A/B with --jar still decides every default.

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

## A/B protocol
Same world copy, same view/simulation distance, 3 runs each,
median: boot Done s, idle RSS after GC, TPS/MSPT avg+p95 with
chunk-gen load (Chunky radius run), GC pause total from
`-Xlog:gc*` if logging cost is acceptable. Keep a flag only if
MSPT p95 or idle RSS improves without TPS loss. Record results
in docs/BENCHMARK.md; estimates until then: TPS +0–5%,
pause spikes down, no 2x claims.

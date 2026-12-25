# Benchmark plan — Kirin 710 (Huawei P Smart S, 4 GB)

Baseline verified 2026-12-25 (PatatasMC 0.3.0, Leaf 26.1.2,
Android OpenJDK 25): Done 81.9 s, TPS 20.0, idle Server RAM
335 MB, system free ~1061 MB, battery 39 °C.

## A/B matrix (same world copy, same plugins, charging, screen off)
1. Stock Leaf + stock Android OpenJDK (baseline)
2. Stock Leaf + Patatas Java
3. Patatas Leaf (Ferrite FastMap on) + stock Java
4. Patatas Leaf + Patatas Java
5. Fabric + Ferrite/Lithium (reference only, user rejected Fabric)

## Metrics, 3 runs each, median
- Boot: process start → Done; CDS cold vs warm separate.
- Idle: RSS after 5 min, heap after GC, system free RAM.
- Load: 1 player join, fly 500 blocks new chunks, 50 villagers,
  redstone clock; TPS/MSPT (spark), chunk load time, temp/battery.
- Soak: 1 h screen-off, wake lock held, no OOM kill.

## Pass criteria
- No world/player data change (hash region files before/after
  load-save round-trip), plugins load, TPS ≥ baseline −0.2,
  idle RSS lower by ≥20 MB for Ferrite claim, boot not slower.
- Any regression → flag off, stock Leaf/Java remain selectable.

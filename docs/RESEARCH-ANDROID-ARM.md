# Ready-made search — Android ARM native Leaf/Java (2026-12-25)

## Verdict
No ready-made **Leaf fork with FerriteCore inside** and no ready-made
**Corretto/GraalVM Android bionic JVM** for a dynamic plugin server.
Ready-made and already used: **Android OpenJDK ARM64 (bionic)** from
AngelAura/Zalith/FCL lineage + stock Leaf jar (Java bytecode is
arch-neutral; native speed comes from JVM + native libs, not a
separate Leaf ARM build).

## What exists
| Option | Android bionic ARM64 | Dynamic plugins | Licence | Verdict |
|---|---|---|---|---|
| ZalithLauncher/Android-OpenJDK-Build (JDK 8/11/17/21/25 aarch64) | Yes | Yes, HotSpot | GPL-2.0+CE (OpenJDK) | Best base; app already downloads AngelAura build of this lineage |
| PojavLauncherTeam/android-openjdk-build-multiarch | Yes, archived | Yes | GPL-2.0+CE | Reference only, superseded |
| FCL/Zalith/Amethyst launchers | Yes, bundled JREs | Client-focused | GPL/LGPL mix | Runtime lineage useful, launcher not needed |
| OpenJDK Mobile (openjdk-mobile) | In progress, iOS HelloWorld pipeline, Android roadmap | Future | GPL-2.0+CE / AGPL tools | Watch, not usable yet |
| Amazon Corretto 25 aarch64 | No — Linux glibc + Alpine musl only | n/a | GPL-2.0+CE | Cherry-pick neutral patches only |
| GraalVM Native Image ANDROID_AARCH64 | AOT only, closed-world | No — dynamic class loading/reflection/plugins need build-time config | GPL-2.0+CE / Oracle terms | Not for Leaf+plugins |
| Leaf (Winds-Studio) | Jar runs on Android JVM | Yes, Paper plugins | Patches MIT/GPL/LGPL/Apache, binaries GPL-3.0-only | Stock engine; already contains 18 Lithium-derived patches in local 26.1.2 checkout |
| FerriteCore | Fabric/NeoForge coremod (Mixin), MIT | No Paper/Leaf plugin | MIT | Port FastMap into Leaf fork |
| Lithium | Fabric/NeoForge mod; parts already ported into Leaf patches | No plugin | LGPL-3.0 (upstream) | Audit existing Leaf Lithium patches before porting more |
| Minexa / Anvil-MC apps | Native Android apps running stock cores | Yes | Minexa GPL-3.0; Anvil closed/premium | Competitors, no Ferrite-Leaf fork |

## What we build
1. **Patatas Java**: fork AngelAura/Zalith Android OpenJDK build,
   server-only stripped ARM64 bionic runtime, phone patches, CDS.
   Plan: `~/workspace/patatas-java/` (README/docs/ROADMAP).
2. **Patatas Leaf**: Leaf fork + Ferrite FastMap blockstate patch
   (MIT-attributed), config-flagged, then VoxelShape interning only
   if measured. Plan: `PLAN.md`. Lithium: first audit the 18
   existing Leaf Lithium patches; port only missing server wins.
3. Benchmark A/B on Kirin 710: `BENCHMARK.md`.

## Estimates (labelled estimates)
- Patatas Java usable v0.1: 1–2 weeks sessions; gain mainly
  size/start/RAM, TPS +0–15%.
- Ferrite FastMap prototype: 1–2 weeks; stable 3–6 weeks;
  idle RAM −20–60 MB estimate, TPS ~unchanged.
- Corretto-tree Android port / Graal JIT: weeks–months, low ROI.

## Sources
- https://github.com/lovehutaocute/Minexa
- https://github.com/ZalithLauncher/Android-OpenJDK-Build
- https://github.com/openjdk-mobile
- https://openjdk-mobile.github.io/openjdk-mobile/
- https://docs.aws.amazon.com/corretto/latest/corretto-25-ug/downloads-list.html
- https://www.graalvm.org/22.0/reference-manual/native-image/Limitations/
- https://ferritecore.org/ferritecore-paper-plugin
- https://play.google.com/store/apps/details?id=com.armmc.app&hl=en-us&gl=us

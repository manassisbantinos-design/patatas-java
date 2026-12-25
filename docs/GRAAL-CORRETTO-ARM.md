# Graal / Corretto / OpenJDK — native Android ARM route (2026-12-25)

Goal (Manassis): ARM native Java for phones, Graal/Corretto-class
speed inside PatatasMC, forked by us if no ready-made exists.
Honest status: **no ready-made Corretto or GraalVM Android bionic
JVM exists for a dynamic Leaf+plugins server** (verified
2026-12-25, see RESEARCH-ANDROID-ARM.md). This file records what
each route really costs so we build the right one first.

## Route comparison

| Route | Android ARM64 bionic today | Dynamic plugins | Licence | Work est. | Gain est. vs stock Android OpenJDK | Verdict |
|---|---|---|---|---|---|---|
| Patatas OpenJDK fork (AngelAura/Zalith lineage) | Yes, already runs Leaf on phone | Yes, HotSpot | GPL-2.0+CE | Usable v0.1 1–2 wks | Size/start/RAM mainly, TPS +0–15% | **Build this first** (in progress, CI running) |
| Corretto patches cherry-picked into Patatas OpenJDK | Patches are platform-neutral where they apply | Yes | GPL-2.0+CE | Days per patch, benchmark-gated | +0–5% TPS est. total | Do selectively after baseline |
| Full Corretto tree ported to Android | No: Corretto aarch64 = Linux glibc + Alpine musl only | Would be yes if ported | GPL-2.0+CE | Weeks–months: bionic platform layer, NDK build, TCK-less validation | Same HotSpot core; no magic over OpenJDK fork | Low ROI, do not fork the whole tree |
| GraalVM JIT (Graal compiler on HotSpot/JVMCI) | No Android build; Linux glibc aarch64 only | Yes on Linux | GPL-2.0+CE (Community) | Months: JVMCI + Graal compiler port to bionic, plus 200–500 MB RAM for the compiler itself (est.) | +10–30% TPS est. on Linux servers; on 4 GB phone RAM cost likely eats the win | Dropped 2026-12-25 for phone; revisit only for desktop/Xeon hosting |
| Graal Native Image (AOT) | ANDROID_AARCH64 target exists | **No**: closed-world, dynamic class loading/reflection/plugins need build-time config | GPL-2.0+CE / Oracle terms | Leaf+plugins would need a closed plugin set baked in | Fast start, low RAM, but no user plugins | Not for PatatasMC Leaf; maybe Pumpkin-style fixed server later |
| OpenJDK Mobile | In progress (iOS pipeline, Android roadmap) | Future | GPL-2.0+CE | Wait + contribute/watch | Unknown | Watch, not usable yet |

## What "ARM native" actually gives us
- Leaf jar is Java bytecode, arch-neutral. Native speed comes
  from the JVM's aarch64 JIT (NEON/ASIMD mandatory in ARMv8,
  CRC/AES/SHA intrinsics by runtime detection — no `-XX:+UseNeon`
  flag exists) plus native libs (Netty, compression, JNA).
- Our wins: stripped server-only runtime (size/RAM), CDS archive
  (boot), G1 phone defaults, `-march=armv8-a+crc` baseline,
  bionic bug fixes (tmpdir/locale/DNS). See docs/ARM-FLAGS.md
  and patches/README.md queue 0001–0009.
- Native libs are the hidden ARM work: JNA dispatch (fixed in
  app 0.2.8), Netty epoll/kqueue transports, libdeflate/cipher
  if Krypton pieces are ported — each needs an Android bionic
  ARM64 build, glibc .so files do not load on Android.

## Decision recorded
1. Patatas OpenJDK fork first, CI baseline, phone benchmark.
2. Cherry-pick Corretto/OpenJDK-upstream ARM patches only with
   A/B wins; never claim Corretto/Graal branding or TCK.
3. Graal JIT: experiment branch exp/graal-jvmci only, JVMCI +
   RAM gate (docs/GRAAL-JVMCI-EXPERIMENT.md); not mainline.
   Native Image: not for dynamic plugins. Documented, not faked.
4. Base fork = FCL/Zalith Android-OpenJDK-Build recipe;
   Corretto/Dragonwell/Kona/BiSheng = cherry-pick queue C1-C5
   with A/B protocol (docs/PATCH-CHERRYPICK-QUEUE.md).

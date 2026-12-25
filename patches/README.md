# Patatas Java patches (planned, in order)

Apply on top of pinned upstream Android OpenJDK. Each patch small, tested
on phone via PatatasMC harness before keeping.

1. `0001-version-vendor.patch` — clean GA-like version (`25.0.x`, no
   `-internal` rejection by Paper/Leaf), vendor `PatatasMC`. Honest, no
   Corretto/Graal/Java SE certified claim.
2. `0002-tmpdir.patch` — default `java.io.tmpdir` inside app-writable dir
   (Android has no `/tmp`; ImageIO/Geyser NoSuchFileException 2026-12-24).
   App-side `-Djava.io.tmpdir` may make this unnecessary — measure first.
3. `0003-systemreport-guard.patch` — guard `SystemReport.getFileStore`
   stack spam on Android.
4. `0004-locale-dns.patch` — locale `en_` floodgate warning, DNS/resolv.conf,
   timezone defaults for bionic.
5. `0005-armv8-tuning.patch` — `-march=armv8-a+crc+crypto` baseline,
   G1GC phone defaults. Benchmark TPS/MSPT/RSS, keep only wins.

No patch files yet: first reproduce unmodified upstream build.

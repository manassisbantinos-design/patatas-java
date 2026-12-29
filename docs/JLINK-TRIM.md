# jlink module trim — gate (patch 0006)

Status 2026-12-29: **gate only, default off.** No trimmed image
is built or shipped; the recipe builds the stock full image.
`scripts/strip-runtime.sh` deletes tools/files from a built
image but cannot shrink `lib/modules` — only a build-time
jlink module list does. This gate is that list plus the checks
a trimmed image must pass before anyone flips it on.

## Why generous first

A missing module breaks plugins at runtime, not build time
(patches/README.md 0006). The config list therefore keeps
`java.se` (desktop for BufferedImage map plugins, logging,
management, naming, net.http, sql/JDBC, xml, prefs, scripting,
instrument, compiler API) plus `jdk.unsupported` (Unsafe),
`jdk.crypto.ec` (TLS), `jdk.charsets`, `jdk.localedata`,
`jdk.management`, `jdk.attach`, `jdk.jfr`, `jdk.zipfs`,
`jdk.httpserver`, `jdk.naming.*`, `jdk.security.*`, `jdk.net`,
`jdk.xml.dom` — and `jdk.compiler` for now, because
runtime-compiling plugins exist. Dropping `jdk.compiler` or
`jdk.localedata` (both large) is a later decision backed by a
plugin survey, not a guess.

Forbidden in a trimmed image: `jdk.jlink`, `jdk.jpackage`,
`jdk.jshell`, `jdk.jconsole`, `jdk.javadoc`, `jdk.jdeps`,
`jdk.jdi`, `jdk.jstatd`, `jdk.hotspot.agent` — build/debug/GUI
tooling a headless phone server cannot use.

## Gate

- `scripts/jlink-trim.sh --check` — off passes; on requires a
  baseline pin (SHA-256 of the sorted stock
  `java --list-modules`) and smoke attestation
  `leaf+geyser+plugins`. Forbidden/duplicate/malformed modules
  and missing required modules fail even when off.
- `--modules` — prints the list only when on; off prints
  nothing, so a recipe consuming it stays stock by default.
- `--plan` — recipe-side jlink command with target aarch64
  Android jmods (host jmods would make a glibc/x86 image).
  No march/LSE/crypto flags: trim is class selection, CPU
  features stay runtime-detected (Kirin 710 ARMv8.0 safe).
- `--verify-dir <jre> [--require]` — parses `MODULES=` from
  `release`, never executes the aarch64 binary. On/`--require`:
  required present, forbidden absent. Off: stock image passes
  as BASELINE with trim candidates listed — never claimed as
  trimmed. Duplicate/malformed names fail always.
- `--compress` stays empty in config until the exact JDK 25
  recipe spelling is verified and a Kirin 710 boot-CPU vs size
  A/B picks a level.

## Flip checklist

1. Baseline module list + SHA-256 from the stock image that
   boots Leaf today; record size of `lib/modules` and image.
2. CI build with the list (one change, recipe image step).
3. `--verify-dir --require` + `verify-jre-artifact.sh` green.
4. Honor 8X smoke: Leaf Done, Geyser ready, test plugins
   (BufferedImage, JDBC, TLS/EC); size/cold-boot/idle-RSS A/B
   vs stock. No gain claim without the A/B numbers.
5. Flip `PATATAS_JLINK_TRIM=on` + pins in the same change.
   CI wiring landed earlier (audit 2026-12-29): `--check` +
   tests pre-build, `--verify-dir` on the artifact (off =
   BASELINE logged, never claimed trimmed). Trimming changes
   `lib/modules`, so it also stales any AppCDS archive
   trained on the stock image — train CDS only after the
   final image is decided (`docs/APPCDS.md`,
   `scripts/test-gates-integration.sh`).

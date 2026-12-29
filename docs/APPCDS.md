# AppCDS gate (dynamic CDS, Android ARM64)

Status 2026-12-29: **gate/design only, default OFF.** No `.jsa`
archive is trained, shipped or loaded by patatas-java. Patch
0007 in `patches/README.md` stays a plan until the flip
checklist below is done on a real device. Nothing here claims
a startup gain.

## Why a gate, and why dynamic

Class-data sharing maps pre-parsed class metadata instead of
re-reading/parsing the Leaf jar on every cold boot — our
visible cost is boot-to-Done. Dynamic CDS
(`-XX:ArchiveClassesAtExit`, JDK 13+; we build 21/25) trains
against a real boot, no hand-maintained classlist.

The catch is validity, not size: an archive is tied to the
exact JDK build, arch, trained jar and object-layout flags
(e.g. CompactObjectHeaders on Java 25, see
`scripts/gc-flags.sh g1-compact`) it was dumped with. Change
any of them and the JVM rejects it. So:

- **Train on target arch only.** An x86_64 CI host cannot dump
  an archive for the aarch64 Android JRE. Training runs on the
  phone (Honor 8X, Kirin 710 ARMv8.0) or a real arm64 runner
  executing the actual image. CDS is class metadata: no
  `-march` bump, no `+lse`/`+crypto`, CPU features stay
  runtime-detected (same rule as `docs/ARM-FLAGS.md`).
- **Ship `-Xshare:auto`, never `on`.** A stale archive (Leaf
  or JRE updated) must fail soft to a normal boot, never
  block a server from starting. `-Xshare:on` is used exactly
  once, on the training device, as the proof boot.
- **Pin provenance.** `config/appcds.env` requires, before
  `PATATAS_APPCDS=on`: SHA-256 of the trained Leaf jar, a JRE
  fingerprint (sha256 of `lib/modules` of the training image)
  and the recorded CompactObjectHeaders state. The archive
  travels with a `.manifest` sidecar carrying the same pins;
  `scripts/appcds.sh --verify-dir --require` fails loud on any
  mismatch, duplicate, placeholder or ELF/zip impostor.

## Coordination warning

The app (`patatasmc-app`, outside this repo) already ships
its own AppCDS (`docs/GC-TUNING.md`). This gate exists so a
JRE-matched archive *can* be added deliberately, not so two
archives fight over the same boot. Before flipping on, decide
which side owns the archive and delete the other path.

## Flip-to-on checklist

1. Train on Honor 8X / arm64 runner with the shipping JRE +
   Leaf jar and the runtime GC/compact-headers flags:
   `java -XX:ArchiveClassesAtExit=patatas-leaf.jsa -jar <leaf.jar> nogui`
   (boot to Done, clean stop). Full plan:
   `scripts/appcds.sh --plan`.
2. Write the `.manifest`, copy pins into `config/appcds.env`,
   flip `PATATAS_APPCDS=on` in the same change.
3. Proof boot on the training device with `-Xshare:on`; no
   CDS mismatch warnings in the log.
4. A/B cold boot to Done with vs without the archive
   (`scripts/benchmark-jre.sh`; CDS cold vs warm separate).
   Keep only if it wins on the phone, not on paper.
5. Retrain + re-pin on every Leaf jar or JRE bump; `--flags`
   emits nothing while off, so a half-wired state cannot
   point the JVM at a nonexistent archive.

Tests: `scripts/test-appcds.sh` (fixtures in mktemp; the
"valid" fixture is a blob + manifest, not a real archive).
CI wiring (`--check` + tests before build, `--verify-dir` on
the artifact) is a separate change once an archive exists to
verify; not added while the state is honestly ABSENT.

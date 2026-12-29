# Usable Java gate — Patatas Java v0.1

Snapshot: 2026-12-25 22:23 Europe/Athens. No publish, no app
download switch, no speed claim.

## Verified state

- GitHub repo exists: `manassisbantinos-design/patatas-java`.
- CI run #15 succeeded in 24m08s, #18 in 26m13s; artifact
  `patatas-java-jre25-aarch64-unmodified` (36.6 MB).
- The artifact was still GitHub-only at the last check; it had not
  been downloaded or verified locally and had not run on the phone.
- Phone baseline: Huawei P Smart S / Kirin 710, Leaf 26.1.2,
  stock Android OpenJDK 25, Done 81.9 s, TPS 20.0, idle Server RAM
  335 MB, system free about 1061 MB, battery 39 °C.
- `scripts/phone-prep.sh` and `scripts/verify-jre-artifact.sh`
  exist. Their negative controls correctly reject the local
  x86_64/glibc JDK. The real AArch64/bionic artifact still needs
  the same gate.
- Archive layout is fixed: archive root is the JRE root, so app
  extraction yields `jre25/bin/java`; no nested `jre25/jre25`.
- This is an unmodified upstream-recipe build. Expected speed/RAM
  delta versus stock is about zero until strip, patches, CDS, or
  cherry-picks pass separate A/B gates.

## Definition of usable

Patatas Java is usable only when all of these are true:

1. The downloaded CI artifact passes the AArch64/bionic verifier:
   `bin/java`, `lib/server/libjvm.so`, `lib/libjava.so`, and
   `lib/libjli.so` present; every shipped `.so` is AArch64; the
   interpreter is Android bionic; no glibc `DT_NEEDED`; release
   metadata is Java 25 / aarch64 when present.
2. Phone preparation produces the app-compatible archive, SHA-256,
   marker, and checklist without changing the archive layout.
3. A reversible phone swap boots Leaf 26.1.2 to Done with the same
   world/plugins/heap. Stock runtime remains available for rollback;
   app data is never cleared.
4. Three-run median A/B versus stock: TPS at least 19.8, boot no
   worse than baseline, idle RAM no worse, no crash/OOM.
5. Geyser becomes ready, an outside Java join succeeds, and a
   one-hour screen-off soak passes with wake/Wifi locks held.
6. Rollback to stock is demonstrated and returns to Done/TPS 20.
7. Only then may Manassis approve making Patatas Java selectable or
   default in the app. Publishing remains a separate approval.

Gain language is stricter than usable language: claim a boot win
only at median improvement of at least 5%, or a RAM win only at
least 20 MB. Otherwise say exactly: works, no proven gain yet.

## Critical path

1. Parent/browser: download the run #15 artifact zip from GitHub.
   A generic terminal subagent cannot perform the signed-in
   browser download.
2. Terminal: run the phone-prep gate from `docs/PHONE-PREP.md` on
   that exact zip and record the verifier output, archive size,
   and SHA-256. Any FAIL stops the swap.
3. Record the exact NDK rNN and boot JDK printed by CI in
   `config/versions.env`; the current file still contains the
   placeholder `self-downloaded-by-pinned-recipe-print-in-ci`.
4. Phone: reversible swap only, delete the stale Leaf/Java 25 CDS
   archive before A/B, keep cold/warm CDS runs separate.
5. Run the three-run median A/B, Geyser/outside-join smoke, and
   one-hour screen-off soak from `docs/PHONE-PREP.md` and
   `docs/BENCHMARK.md`.
6. If usable passes, strip default profile first and A/B it.
   Aggressive strip is separate because it can break AWT/ImageIO.
   Then patches/CDS/cherry-picks one at a time, each benchmark-gated.

## Documentation debt

Fixed 2026-12-25 22:23: README/BUILDING/ROADMAP now state CI
#15/#18 green, artifact GitHub-only, phone gate pending.

Do not mark phone test, strip-on-real-image, release, or app switch
complete from CI success alone.

## Blockers

- Signed-in browser artifact download: parent/browser task.
- Real artifact verification: blocked on that download.
- Phone swap/A/B/soak: blocked on verification and phone access.
- Exact NDK rNN: needs CI log value recorded; do not invent it.

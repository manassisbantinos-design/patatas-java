# Native compression — libdeflate + zstd (bionic ARM64)

Status 2026-12-29: **design + gate only. No `.so` is built,
shipped or loaded.** `config/native-compression.env` defaults to
`off`; flipping it on without pinned upstream version + SHA-256
fails loud. Nothing here claims a compression/TPS gain.

## Why

Chunk save/load and network compression are native-code work.
Leaf/Krypton-class stacks can use libdeflate (zlib-format,
faster than stock zlib) and zstd, but only as Android **bionic
ARM64** builds — a glibc `.so` does not load on Android at all
(`libc.so.6` / `GLIBC_` symbol versions), and an ARMv8.2-flagged
build SIGILLs on ARMv8.0 phones. The gate exists before the
build so neither mistake can enter the artifact silently.

## Kirin 710 safety rules (non-negotiable)

- Target `aarch64-linux-android24` (matches the JRE build's
  API-24 patch in `.github/workflows/build.yml`).
- CFLAGS exactly `-O2 -moutline-atomics` (strict allowlist in
  `scripts/native-compression.sh --check`, same rule as
  `scripts/arm-flags.sh`). No `-march` bump, no `+lse`, no
  `+crypto`, no `-mcpu`: Kirin 710 is ARMv8.0 without LSE, and
  crypto extensions are optional there. libdeflate/zstd do
  runtime CPU-feature dispatch internally — that is the safe
  path to their fast paths, not compiler flags.
- Same NDK clang as the pinned JRE recipe (record its rNN in
  `config/versions.env` before the first native build).

## Gate (`scripts/native-compression.sh`)

| Mode | Behaviour |
|---|---|
| `--check` | Validates config. Off = pass (absent is expected). On + unpinned version/SHA-256 or non-baseline CFLAGS = fail. |
| `--plan` | Prints target/flags/outputs/verify steps. Builds and downloads nothing; states `.so` ABSENT. |
| `--verify-dir <dir> [--require]` | Each of `libdeflate.so`/`libzstd.so` under `<dir>`: AArch64 `DYN` ELF, `DT_NEEDED` bionic `libc.so`, never `libc.so.6`/`libstdc++.so.6`, no `GLIBC_` versions, expected export (`libdeflate_alloc_compressor` / `ZSTD_compress`), no duplicates. Missing = reported `ABSENT`, passes only when off and not `--require`; present-but-wrong fails even when off. |

CI (`.github/workflows/build.yml`): `--check` + `--plan` before
the build, `--verify-dir /tmp/jre-check` in the verify step.
While off, CI logs `ABSENT` — that is the honest state, not a
pass for the libraries themselves.

Mirror tests: `bash scripts/test-native-compression.sh`
(16 cases: off/on/unpinned/bad-sha, `+lse`/`+crypto` rejection,
empty/required/missing dirs, host glibc `.so` rejection, clang
cross-compiled AArch64 stub pair pass, duplicate rejection).
Stubs live in `mktemp` and are deleted; they prove gate logic,
not the real libraries.

## Flip-to-on checklist (future, in order)

1. Pin libdeflate + zstd versions and source-tarball SHA-256 in
   `config/native-compression.env` from the upstream releases
   (same commit as the build step; no guessed checksums).
2. Add the CI build step (NDK clang, flags above, outputs to
   `lib/patatas-native/`), set `PATATAS_NATIVE_COMPRESSION=on`,
   `--verify-dir --require` must pass in CI.
3. Consumer wiring is separate and later: nothing loads these
   yet. App/Leaf `System.load` + fallback-to-stock-zlib on load
   failure must land before any user-facing claim.
4. Honor 8X phone test: dlopen + compress/decompress round-trip,
   then A/B chunk save/load MSPT vs stock. Gain is claimed only
   from that A/B, never from the presence of the `.so`.

## Relation to AES / CompactHeaders / ContendedPadding

Unchanged by this gate: AES/SHA intrinsics stay HotSpot runtime
detection (no `+crypto`, see `docs/ARM-FLAGS.md`);
`-XX:+UseCompactObjectHeaders` stays probed per-build by
`scripts/gc-flags.sh` preset `g1-compact` (required-flag
fail-loud); `ContendedPaddingWidth` is not set anywhere yet —
audit it with a false-sharing A/B before adding, do not cargo-
cult a value.

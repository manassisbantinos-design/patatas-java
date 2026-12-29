#!/usr/bin/env bash
# Patatas AppCDS gate: dynamic CDS archive for Android ARM64.
# Design: docs/APPCDS.md.
#
# Honest status: this script trains NOTHING and ships NOTHING.
# No .jsa exists in this repo or the JRE artifact, and nothing
# loads one from here. What exists is the fail-loud gate a
# future archive must pass, so a stale archive (wrong JDK
# build, wrong Leaf jar, wrong object layout) can never be
# wired in silently, and a mismatched one can never block
# boot (-Xshare:auto only, never on).
#
# Key constraint this encodes: a CDS archive must be dumped
# by the same JDK build on the same arch that will load it.
# An x86_64 CI host cannot train an archive for the aarch64
# Android JRE; training happens on-device (Honor 8X / target
# phone) or on a real arm64 runner running the actual image.
#
# Usage:
#   appcds.sh --check
#       Validate config/appcds.env. Default off = pass (absent
#       is the expected state). On without jar/JRE pins and a
#       recorded CompactObjectHeaders state = fail.
#   appcds.sh --plan
#       Print the exact training + runtime plan. Trains and
#       downloads nothing; states the archive is ABSENT.
#   appcds.sh --flags
#       Print runtime JVM flags for the app to append, ONLY
#       when on. When off prints nothing on stdout (appending
#       an archive flag for a nonexistent archive is the bug
#       this prevents). Archive path is the bare filename;
#       the app prefixes its private-storage directory.
#   appcds.sh --verify-dir <dir> [--require]
#       Verify the archive under <dir>: exactly one copy,
#       non-trivial size, not an ELF/zip/script masquerading
#       as .jsa, plus a sidecar manifest
#       (<archive>.manifest) whose jar_sha256 /
#       jre_fingerprint / compact_headers / xshare lines match
#       config exactly. If the dir also contains the actual
#       image (lib/modules), its sha256 must equal the
#       manifest jre_fingerprint: manifest+config agreeing
#       with each other is NOT enough, because a jlink trim
#       or any JRE rebuild changes lib/modules and silently
#       stales the archive (gate-interaction audit 2026-12-29).
#       No lib/modules in dir = fingerprint explicitly
#       reported NOT checked against an image. Missing
#       archive: pass only when off AND --require absent
#       (reported ABSENT, never present).
#       Present-but-wrong fails even when off. This is a
#       staging check, NOT proof the JVM accepts the archive:
#       that proof is a training-device boot with
#       -Xshare:on once, then shipping with auto (see plan).
#
# Test hook: PATATAS_APPCDS_ENV_FILE overrides the config path
# (used by scripts/test-appcds.sh fixtures only).
set -euo pipefail
cd "$(dirname "$0")/.."
ENV_FILE="${PATATAS_APPCDS_ENV_FILE:-config/appcds.env}"
[ -f "$ENV_FILE" ] || { echo "FAIL config not found: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

check() {
  case "${PATATAS_APPCDS:-}" in
    off|on) ;;
    *) echo "FAIL PATATAS_APPCDS must be off|on, got: ${PATATAS_APPCDS:-<unset>}" >&2; return 1 ;;
  esac
  if [ "${PATATAS_APPCDS_MODE:-}" != "dynamic" ]; then
    echo "FAIL PATATAS_APPCDS_MODE must be dynamic (ArchiveClassesAtExit), got: ${PATATAS_APPCDS_MODE:-<unset>}" >&2
    return 1
  fi
  # Bare .jsa filename: no directories, no traversal, no spaces.
  if ! printf '%s' "${PATATAS_APPCDS_ARCHIVE:-}" | grep -qE '^[A-Za-z0-9][A-Za-z0-9._-]*\.jsa$'; then
    echo "FAIL PATATAS_APPCDS_ARCHIVE must be a bare *.jsa filename, got: ${PATATAS_APPCDS_ARCHIVE:-<unset>}" >&2
    return 1
  fi
  if [ "${PATATAS_APPCDS_XSHARE:-}" != "auto" ]; then
    echo "FAIL PATATAS_APPCDS_XSHARE must be auto (stale archive fails soft, never blocks boot), got: ${PATATAS_APPCDS_XSHARE:-<unset>}" >&2
    return 1
  fi
  if [ "$PATATAS_APPCDS" = "on" ]; then
    local name val var
    for name in JAR_SHA256 JRE_FINGERPRINT; do
      var="PATATAS_APPCDS_${name}"; val="${!var:-}"
      if ! printf '%s' "$val" | grep -qE '^[0-9a-f]{64}$'; then
        echo "FAIL PATATAS_APPCDS_${name} unpinned/invalid while on (need 64 lowercase hex from the training run)" >&2
        return 1
      fi
    done
    case "${PATATAS_APPCDS_COMPACT_HEADERS:-}" in
      on|off) ;;
      *) echo "FAIL PATATAS_APPCDS_COMPACT_HEADERS must be on|off while on (training/runtime layout must match), got: ${PATATAS_APPCDS_COMPACT_HEADERS:-<unset>}" >&2; return 1 ;;
    esac
    echo "OK AppCDS ON (dynamic, $PATATAS_APPCDS_ARCHIVE, -Xshare:auto, compact-headers=$PATATAS_APPCDS_COMPACT_HEADERS, jar+JRE pinned)"
  else
    echo "OK AppCDS OFF (default): no archive trained/shipped/loaded by patatas-java"
  fi
}

plan() {
  check >/dev/null
  cat <<EOF
PLAN ONLY — nothing is trained, built or downloaded here.
  archive:  $PATATAS_APPCDS_ARCHIVE (dynamic CDS, mode=$PATATAS_APPCDS_MODE)
  train:    ON THE TARGET ARCH ONLY, with the exact Patatas
            JRE image + Leaf jar that will ship. An x86_64 CI
            host cannot dump an aarch64 archive; use the phone
            (Honor 8X, Kirin 710 ARMv8.0) or a real arm64
            runner. No march/LSE/crypto flags involved: CDS is
            class metadata, CPU features stay runtime-detected.
            Training boot (once, to Done, then clean stop):
              java -XX:ArchiveClassesAtExit=$PATATAS_APPCDS_ARCHIVE \\
                   -jar <leaf.jar> nogui
            with the SAME GC/CompactObjectHeaders flags the
            runtime will use; record that state in config.
  manifest: write $PATATAS_APPCDS_ARCHIVE.manifest next to it:
              jar_sha256=<sha256 of trained Leaf jar>
              jre_fingerprint=<sha256 of lib/modules trained with>
              compact_headers=on|off
              xshare=auto
            and copy the same pins into config/appcds.env
            in the same change that flips PATATAS_APPCDS=on.
  prove:    one boot on the training device with
            -XX:SharedArchiveFile=$PATATAS_APPCDS_ARCHIVE -Xshare:on
            (hard-fail mode ONLY for this proof; if the JVM
            rejects the archive we want to know), check the
            log has no CDS mismatch warning, then A/B cold
            boot to Done with vs without the archive
            (scripts/benchmark-jre.sh, CDS cold vs warm kept
            separate) before any startup gain is claimed.
  ship:     runtime flags from: scripts/appcds.sh --flags
            (-Xshare:auto: Leaf jar update or JRE update makes
            the archive stale and the JVM falls back to a
            normal boot instead of refusing to start; retrain
            and re-pin on every Leaf/JRE bump).
  order:    decide the FINAL image first (jlink trim on/off,
            module list, compress), THEN train. Trimming or
            rebuilding changes lib/modules, which changes the
            fingerprint and stales any archive trained before
            it; strip-runtime.sh does not touch lib/modules.
            Native .so staging (lib/patatas-native/) does not
            affect the archive. Verify against the JRE dir
            itself, not an archive-only staging dir, so the
            fingerprint is checked against the real image.
  gate:     scripts/appcds.sh --verify-dir <jre-dir> --require
            must pass before packaging; coordinate with the
            app's existing AppCDS first (docs/APPCDS.md) so
            two archives do not fight.
  state:    appcds=$PATATAS_APPCDS; archive ABSENT until a
            training run on target arch produces and proves it
EOF
}

flags() {
  check >/dev/null
  if [ "$PATATAS_APPCDS" = "on" ]; then
    echo "-XX:SharedArchiveFile=$PATATAS_APPCDS_ARCHIVE -Xshare:auto"
  else
    echo "AppCDS off: no archive flags emitted" >&2
  fi
}

verify_dir() {
  local dir="${1:?usage: appcds.sh --verify-dir <dir> [--require]}"
  local require="${2:-}"
  check >/dev/null
  [ -d "$dir" ] || { echo "FAIL verify dir not found: $dir" >&2; return 1; }
  local found count
  found="$(find "$dir" -name "$PATATAS_APPCDS_ARCHIVE" -type f | sort)"
  count="$(printf '%s' "$found" | grep -c . || true)"
  if [ -z "$found" ]; then
    if [ "$PATATAS_APPCDS" = "on" ] || [ "$require" = "--require" ]; then
      echo "FAIL $PATATAS_APPCDS_ARCHIVE ABSENT under $dir but AppCDS is required/on; refusing to pretend it shipped" >&2
      return 1
    fi
    echo "ABSENT $PATATAS_APPCDS_ARCHIVE under $dir (AppCDS off; expected, not a pass for an archive)"
    return 0
  fi
  if [ "$count" -gt 1 ]; then
    echo "FAIL multiple $PATATAS_APPCDS_ARCHIVE under $dir (ambiguous which one loads):" >&2
    printf '%s\n' "$found" >&2; return 1
  fi
  local size magic
  size="$(stat -c%s "$found")"
  if [ "$size" -lt 4096 ]; then
    echo "FAIL $found is $size bytes; a real dynamic archive is far larger (truncated/placeholder?)" >&2
    return 1
  fi
  magic="$(head -c4 "$found" | od -An -tx1 | tr -d ' \n')"
  case "$magic" in
    7f454c46) echo "FAIL $found is an ELF binary, not a CDS archive" >&2; return 1 ;;
    504b0304) echo "FAIL $found is a zip/jar, not a CDS archive" >&2; return 1 ;;
    2321*)    echo "FAIL $found is a script (#!), not a CDS archive" >&2; return 1 ;;
  esac
  local manifest="$found.manifest" line
  [ -f "$manifest" ] || { echo "FAIL manifest missing: $manifest (archive without provenance is not shippable)" >&2; return 1; }
  # Duplicate keys are ambiguous provenance: grep -qx would pass if
  # ANY copy matches the pin while head -1 (fingerprint check) reads
  # another. Reject any repeated key= line outright.
  local dup_key
  dup_key="$(sed -n 's/^\([A-Za-z0-9_]*\)=.*/\1/p' "$manifest" | sort | uniq -d | head -1)"
  if [ -n "$dup_key" ]; then
    echo "FAIL manifest $manifest has duplicate key: $dup_key (ambiguous provenance)" >&2
    return 1
  fi
  # Unknown keys are ambiguous provenance too: a manifest from
  # a different/newer scheme must fail loud, not be half-read.
  local bad_key
  bad_key="$(sed -n 's/^\([A-Za-z0-9_]*\)=.*/\1/p' "$manifest" \
    | grep -vxE 'jar_sha256|jre_fingerprint|compact_headers|xshare' \
    | head -1 || true)"
  if [ -n "$bad_key" ]; then
    echo "FAIL manifest $manifest has unknown key: $bad_key (not in jar_sha256/jre_fingerprint/compact_headers/xshare)" >&2
    return 1
  fi
  # Every non-empty line must be a well-formed known key=value with
  # a sane value: junk lines ("jar_sha256 =...", comments, empty
  # values) were silently ignored while off, then half-read later.
  local bad_line
  bad_line="$(grep -vE '^(jar_sha256|jre_fingerprint)=[0-9a-f]{64}$|^compact_headers=(on|off)$|^xshare=auto$' "$manifest" | head -1 || true)"
  if [ -n "$bad_line" ]; then
    echo "FAIL manifest $manifest has malformed line: $bad_line (want jar_sha256/jre_fingerprint 64-hex, compact_headers on|off, xshare=auto)" >&2
    return 1
  fi
  for line in "xshare=auto"; do
    grep -qx "$line" "$manifest" || { echo "FAIL manifest $manifest lacks exact line: $line" >&2; return 1; }
  done
  if [ "$PATATAS_APPCDS" = "on" ] || [ "$require" = "--require" ]; then
    for line in "jar_sha256=$PATATAS_APPCDS_JAR_SHA256" \
                "jre_fingerprint=$PATATAS_APPCDS_JRE_FINGERPRINT" \
                "compact_headers=$PATATAS_APPCDS_COMPACT_HEADERS"; do
      grep -qx "$line" "$manifest" \
        || { echo "FAIL manifest $manifest does not match config pin: $line (stale archive for this jar/JRE/layout)" >&2; return 1; }
    done
  fi
  # Fingerprint vs the ACTUAL image, when the image is in the
  # dir. Without this, manifest+config can agree with each
  # other while both are stale for the shipped lib/modules
  # (jlink trim / JRE rebuild after training): gate passes,
  # JVM silently ignores the archive under -Xshare:auto, and
  # the claimed CDS gain is fiction. Present image + mismatch
  # fails even when off (present-but-wrong rule).
  local modules mcount mfp actual
  modules="$(find "$dir" -path '*/lib/modules' -type f | sort)"
  mcount="$(printf '%s' "$modules" | grep -c . || true)"
  if [ -z "$modules" ]; then
    echo "NOTE fingerprint NOT checked against an image (no lib/modules under $dir; manifest/config agreement only — verify against the JRE dir before packaging)"
  elif [ "$mcount" -gt 1 ]; then
    echo "FAIL multiple lib/modules under $dir (ambiguous which image the archive must match):" >&2
    printf '%s\n' "$modules" >&2; return 1
  else
    mfp="$(sed -n 's/^jre_fingerprint=//p' "$manifest" | head -1)"
    if ! printf '%s' "$mfp" | grep -qE '^[0-9a-f]{64}$'; then
      echo "FAIL manifest $manifest has no valid jre_fingerprint but an image is present ($modules); archive provenance unverifiable" >&2
      return 1
    fi
    command -v sha256sum >/dev/null \
      || { echo "FAIL sha256sum not available; cannot check fingerprint against $modules" >&2; return 1; }
    actual="$(sha256sum "$modules" | awk '{print $1}')"
    if [ "$actual" != "$mfp" ]; then
      echo "FAIL stale archive: manifest jre_fingerprint=$mfp but actual $modules sha256=$actual (image changed after training — jlink trim/rebuild? retrain + re-pin, see --plan order)" >&2
      return 1
    fi
    echo "OK fingerprint matches actual image $modules"
  fi
  echo "OK $found ($size bytes, manifest present; JVM acceptance still needs the -Xshare:on proof boot, see --plan)"
}

case "${1:-}" in
  --check) check ;;
  --plan) plan ;;
  --flags) flags ;;
  --verify-dir) verify_dir "${2:-}" "${3:-}" ;;
  *) echo "usage: appcds.sh [--check|--plan|--flags|--verify-dir <dir> [--require]]" >&2; exit 2 ;;
esac

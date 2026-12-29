#!/usr/bin/env bash
# Mirror tests for scripts/native-compression.sh. Everything is
# built in a mktemp dir and deleted on exit: the stub .so files
# here are TEST FIXTURES (empty exported symbols), never shipped
# and never evidence that libdeflate/zstd themselves are built.
# Run: bash scripts/test-native-compression.sh
set -uo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
expect() { # <want-rc:0|1> <label> <cmd...>
  local want="$1" label="$2"; shift 2
  "$@" >"$TMP/out" 2>&1; local rc=$?
  if { [ "$want" = 0 ] && [ "$rc" = 0 ]; } || { [ "$want" != 0 ] && [ "$rc" != 0 ]; }; then
    echo "PASS $label (rc=$rc)"; pass=$((pass+1))
  else
    echo "FAIL $label (want rc~$want, got $rc)"; sed 's/^/    /' "$TMP/out"; fail=$((fail+1))
  fi
}
mk_env() { # <file> <mode> <cflags> <ld-ver> <ld-sha> <z-ver> <z-sha>
  cat >"$1" <<EOF
PATATAS_NATIVE_COMPRESSION="$2"
PATATAS_NATIVE_ANDROID_API="24"
PATATAS_NATIVE_CFLAGS="$3"
PATATAS_LIBDEFLATE_VERSION="$4"
PATATAS_LIBDEFLATE_SHA256="$5"
PATATAS_ZSTD_VERSION="$6"
PATATAS_ZSTD_SHA256="$7"
EOF
}
SHA="$(printf 'a%.0s' $(seq 64))"
mk_env "$TMP/off.env"    off "-O2 -moutline-atomics" "" "" "" ""
mk_env "$TMP/on.env"     on  "-O2 -moutline-atomics" "1.0" "$SHA" "1.0" "$SHA"
mk_env "$TMP/unpinned.env" on "-O2 -moutline-atomics" "" "" "" ""
mk_env "$TMP/badsha.env" on  "-O2 -moutline-atomics" "1.0" "xyz" "1.0" "$SHA"
mk_env "$TMP/lse.env"    off "-O2 -march=armv8.2-a+lse" "" "" "" ""
mk_env "$TMP/crypto.env" off "-O2 -march=armv8-a+crypto" "" "" "" ""

S="scripts/native-compression.sh"
expect 0 "default config --check (off)"        bash $S --check
expect 0 "off fixture --check"  env PATATAS_NATIVE_ENV_FILE="$TMP/off.env" bash $S --check
expect 0 "on+pinned fixture --check" env PATATAS_NATIVE_ENV_FILE="$TMP/on.env" bash $S --check
expect 1 "on unpinned fails loud" env PATATAS_NATIVE_ENV_FILE="$TMP/unpinned.env" bash $S --check
expect 1 "on bad sha fails loud"  env PATATAS_NATIVE_ENV_FILE="$TMP/badsha.env" bash $S --check
expect 1 "+lse cflags rejected (Kirin710)"    env PATATAS_NATIVE_ENV_FILE="$TMP/lse.env" bash $S --check
expect 1 "+crypto cflags rejected (Kirin710)" env PATATAS_NATIVE_ENV_FILE="$TMP/crypto.env" bash $S --check
expect 0 "--plan prints, builds nothing" bash $S --plan
grep -q 'ABSENT' "$TMP/out" && echo "PASS plan states .so ABSENT" && pass=$((pass+1)) \
  || { echo "FAIL plan must state .so ABSENT"; fail=$((fail+1)); }

mkdir -p "$TMP/empty"
expect 0 "verify empty dir, off = ABSENT ok" bash $S --verify-dir "$TMP/empty"
expect 1 "verify empty dir --require fails" bash $S --verify-dir "$TMP/empty" --require
expect 1 "verify empty dir, on fails" env PATATAS_NATIVE_ENV_FILE="$TMP/on.env" bash $S --verify-dir "$TMP/empty"
expect 1 "verify missing dir fails" bash $S --verify-dir "$TMP/nope"

# Present-but-wrong must fail even when off: host glibc/x86_64 lib
# renamed to libzstd.so (arch + libc.so.6 + GLIBC_ all wrong).
mkdir -p "$TMP/wrong"
HOST_LIB="$(ls /usr/lib/x86_64-linux-gnu/libz.so.1 /lib/x86_64-linux-gnu/libz.so.1 2>/dev/null | head -1)"
if [ -n "$HOST_LIB" ]; then
  cp "$HOST_LIB" "$TMP/wrong/libzstd.so"
  expect 1 "glibc/x86_64 .so rejected even when off" bash $S --verify-dir "$TMP/wrong"
else
  echo "SKIP host-lib fixture (no libz.so.1 found)"
fi

# Pass-path fixture: clang cross-compiled AArch64 stub .so pair
# linked against a stub bionic-soname libc.so. Proves the gate's
# ELF/NEEDED/symbol logic; proves nothing about real libs.
if command -v clang >/dev/null; then
  mkdir -p "$TMP/good/lib/patatas-native" "$TMP/stub"
  echo 'void __patatas_stub(void){}' >"$TMP/stub/empty.c"
  clang -target aarch64-linux-android24 -nostdlib -shared \
    -Wl,-soname,libc.so -o "$TMP/stub/libc.so" "$TMP/stub/empty.c" 2>"$TMP/clang.log" \
  && printf 'void *libdeflate_alloc_compressor(int l){(void)l;return 0;}\n' >"$TMP/stub/ld.c" \
  && printf 'unsigned long ZSTD_compress(void*d,unsigned long c,const void*s,unsigned long n,int l){(void)d;(void)c;(void)s;(void)l;return n;}\n' >"$TMP/stub/z.c" \
  && clang -target aarch64-linux-android24 -nostdlib -shared -moutline-atomics \
       -o "$TMP/good/lib/patatas-native/libdeflate.so" "$TMP/stub/ld.c" \
       -L"$TMP/stub" -Wl,--no-as-needed -lc 2>>"$TMP/clang.log" \
  && clang -target aarch64-linux-android24 -nostdlib -shared -moutline-atomics \
       -o "$TMP/good/lib/patatas-native/libzstd.so" "$TMP/stub/z.c" \
       -L"$TMP/stub" -Wl,--no-as-needed -lc 2>>"$TMP/clang.log" \
  && expect 0 "aarch64 bionic stub pair passes --require" \
       env PATATAS_NATIVE_ENV_FILE="$TMP/on.env" bash $S --verify-dir "$TMP/good" --require \
  || { echo "FAIL stub fixture build/verify"; sed 's/^/    /' "$TMP/clang.log" "$TMP/out" 2>/dev/null; fail=$((fail+1)); }
  # Duplicate .so = ambiguous load, must fail.
  cp "$TMP/good/lib/patatas-native/libzstd.so" "$TMP/good/libzstd.so" 2>/dev/null \
    && expect 1 "duplicate libzstd.so rejected" bash $S --verify-dir "$TMP/good" --require
else
  echo "SKIP clang stub fixture (no clang)"
fi

echo "--- $pass passed, $fail failed"
[ "$fail" = 0 ]

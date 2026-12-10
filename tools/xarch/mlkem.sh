#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Builds libs/cutil and libs/security for every target in the matrix and runs
# mlkem-probe.c on each: NIST's ACVP SHA3-256, SHA3-512, SHAKE128 and SHAKE256
# files, the multi-block SHAKE outputs of shake_squeeze.vec, and both
# ML-KEM-768 files (FIPS 203 key generation, encapsulation, decapsulation,
# and the section 7 checks, through the deterministic forms and the public
# calls). Keccak's lanes are 64-bit words read from and written to bytes, and
# ML-KEM packs 12-, 10-, 4- and 1-bit fields into bytes, so byte order and
# word size are exactly what this asks about: the 32-bit little-endian
# target, the three 64- and 32-bit big-endian ones, and the strict-alignment
# one.
#
# Run it in the ghoti-xarch image, from the directory holding suite/ and
# libs/, with the two libraries staged as committed at /deps
# (suite/tools/xarch/mlkem-host.sh does that):
#
#   podman run --rm -v "$PWD:/work:ro,z" -v <scratch>/deps:/deps:ro,z \
#     ghoti-xarch:sid-gcc16 bash /work/suite/tools/xarch/mlkem.sh
#
# What it does, in order:
#
#   1. Checks the machinery: the s390x probe is a big-endian s390x ELF, does
#      not run on this host without qemu, and under qemu it does. A foreign
#      result that was quietly the host's would pass everything below.
#   2. For each target, compiles ALL the sources of cutil and security, each
#      with its own library's flags and -Werror (a cutil source that refuses
#      the target with its own #error is named and left out, which only
#      32-bit powerpc's atomics do), links mlkem-probe.c against both as
#      archives (nothing stubbed: the wipe, the comparison and the kernel
#      generator are the library's own), runs it under qemu-user (the host's
#      directly), and requires every case to pass and its output to be
#      IDENTICAL to the host's apart from the sizeof line. The host's run must
#      have run the case counts pinned below.
#   3. Plants a defect in one copy of security's sources, the second Keccak
#      round constant changed by one bit, built for s390x against that
#      target's other objects, and requires the probe to fail. A comparison
#      that has never been seen to fail may be comparing nothing.
#
# What it cannot show, and does not claim: the unit tests are gtest binaries
# and the image has no cross C++ library, so this is the probe and not
# `make test`; the constant-time and stack gates do not run under qemu-user;
# and qemu-user is not hardware. Exit status 0 only if every target passed
# and matched the host, and the planted build did not.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/targets.sh"
DEPS=${DEPS:-/deps}
for l in cutil security; do
  [ -d "$DEPS/$l/src" ] || { echo "mlkem.sh: no $DEPS/$l/src (mlkem-host.sh stages the libraries as committed)" >&2; exit 2; }
done
CUTIL=$DEPS/cutil SECURITY=$DEPS/security
VEC=$SECURITY/tests/data/vectors
B=${B:-/tmp/xarch-mlkem}
case "$B" in
  /*) ;;
  *) echo "mlkem.sh: B must be an absolute path, got '$B'" >&2; exit 2 ;;
esac
case "$B" in
  ""|/|/tmp|/tmp/|/work|/work/*|"$HOME"|"$HOME"/)
    echo "mlkem.sh: refusing B='$B' (it is deleted and recreated)" >&2; exit 2 ;;
esac
rm -rf "$B"
mkdir -p "$B/include/ghoti.io/cutil" "$B/include/ghoti.io/security"
gen() {
  cat > "$B/include/ghoti.io/$1/libver_gen.h" <<H
#ifndef $2
#define $2
#define GHOTIIO_$3_NAME ghotiio_$1_xarch
#define GHOTIIO_$3_VERSION "0.0.0-xarch"
#define GHOTIIO_$3_VERSION_MAJOR 0
#define GHOTIIO_$3_VERSION_MINOR 0
#define GHOTIIO_$3_VERSION_PATCH 0
#endif
H
}
gen cutil GHOTIIO_CUTIL_LIBVER_GEN_H CUTIL
gen security GHOTI_IO_GSEC_LIBVER_GEN_H SECURITY
DEPINC="-I $CUTIL/include -I $SECURITY/include"
CUFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wno-error=maybe-uninitialized -Wno-error=unused-function -Wfatal-errors -std=c17 -D_FILE_OFFSET_BITS=64 -O2 -g -fvisibility=hidden -DGHOTIIO_CUTIL_BUILD"
SEFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wno-error=type-limits -Wfloat-conversion -fstrict-aliasing -Wstrict-aliasing=1 -Wno-error=unused-function -Wfatal-errors -std=c17 -O2 -g -fvisibility=hidden -DGSEC_BUILD"
JOBS=${JOBS:-$(nproc)}

# The cases each file must run on the host: an AFT case is one, a Monte Carlo
# chain one, a shake_squeeze case two (one call, and a byte at a time), and in
# the ML-KEM files a key generation two (the vector, and the pair through the
# public calls), a decapsulation two and each check two (internal and public).
PINNED="sha3_256 152 cases, 0 failed
sha3_512 87 cases, 0 failed
shake128 269 cases, 0 failed
shake256 237 cases, 0 failed
shake_squeeze 144 cases, 0 failed
mlkem768 135 cases, 0 failed
mlkem768_tr1 149 cases, 0 failed"

compile_tree() {   # LIB FLAGS INCLUDES OBJDIR CC ROOT
  local lib=$1 fl=$2 inc=$3 od=$4 cc=$5 root=$6 f rel o bad=0
  mkdir -p "$od"
  for f in $(find "$root/src" -name '*.c' ! -name '*.template.c' ! -name float_identifier.c | sort); do
    rel=${f#$root/src/}
    o=$od/$lib-$(echo "$rel" | tr / _ | sed 's/\.c$/.o/')
    while [ "$(jobs -r | wc -l)" -ge "$JOBS" ]; do wait -n; done
    ( $cc $fl $inc -I "$root/src" -c "$f" -o "$o" > "$o.log" 2>&1 || { echo "FAIL $lib $rel"; head -8 "$o.log"; touch "$o.failed"; } ) &
  done
  wait
  ls "$od"/$lib-*.failed >/dev/null 2>&1 && bad=1
  return $bad
}

build_cutil() {    # NAME CC [QEMU] -> $B/NAME/cutil
  local name=$1 cc=$2 qemu=${3:-} d=$B/$1 f32 f64
  mkdir -p "$d/include/ghoti.io/cutil"
  $cc -std=c17 -O2 "$CUTIL/src/float_identifier.c" -o "$d/float_identifier" || return 1
  f32=$(xarch_run "$name" "$qemu" "$d/float_identifier" 32) || return 1
  f64=$(xarch_run "$name" "$qemu" "$d/float_identifier" 64) || return 1
  [ -n "$f32" ] && [ -n "$f64" ] || return 1
  sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" "$CUTIL/src/float.h.template" > "$d/include/ghoti.io/cutil/float.h"
  # A cutil source that refuses this target with its own #error (atomic.c
  # needs lock-free 8-byte atomics, which 32-bit powerpc does not have) is
  # named and left out; any other failure fails the build. Both libraries go
  # in as archives, so only what the probe reaches is linked (security's AES
  # dispatch, which uses those atomics, is not), and the link fails if the
  # probe reaches a source left out.
  local f bad=0
  compile_tree cutil "$CUFLAGS" "$DEPINC -I $d/include -I $B/include" "$d/cutil" "$cc" "$CUTIL" > "$d/cutil.log"
  for f in "$d"/cutil/*.failed; do
    [ -e "$f" ] || continue
    if grep -q 'error: #error' "${f%.failed}.log"; then
      echo "   cutil refuses this target: $(basename "${f%.o.failed}" | sed 's/^cutil-//').c ($(grep -m1 'error: #error' "${f%.failed}.log" | sed 's/.*#error //'))"
      rm -f "${f%.failed}" "$f"
    else
      cat "$d/cutil.log"; bad=1
    fi
  done
  [ $bad -eq 0 ] || return 1
  "${cc%gcc}ar" rcs "$d/libcutil.a" "$d"/cutil/*.o
}

build() {          # NAME CC [SECURITY-ROOT] [CUTIL-FROM] -> $B/NAME/mlkem-probe
  local name=$1 cc=$2 root=${3:-$SECURITY} from=${4:-$1} d=$B/$1
  mkdir -p "$d/secobj"; rm -f "$d"/secobj/*
  local inc="-I $CUTIL/include -I $root/include -I $B/$from/include -I $B/include"
  compile_tree security "$SEFLAGS" "$inc" "$d/secobj" "$cc" "$root" || return 1
  rm -f "$d/libsecurity.a"
  "${cc%gcc}ar" rcs "$d/libsecurity.a" "$d"/secobj/*.o || return 1
  $cc -std=c17 -O2 -g -pedantic-errors -Wall -Wextra -Werror $inc -I "$root/src" "$HERE/mlkem-probe.c" \
    "$d/libsecurity.a" "$B/$from/libcutil.a" -pthread -lm -o "$d/mlkem-probe" || return 1
}

run() { xarch_run "$2" "$3" "$B/$1/mlkem-probe" "$VEC" > "$B/$1/probe.out" 2> "$B/$1/probe.err"; }

status=0
fail() { echo "FAIL: $*"; status=1; }
same_as_host() { cmp -s <(grep -v '^sizeof' "$B/x86_64-linux-gnu/probe.out") <(grep -v '^sizeof' "$B/$1/probe.out"); }

echo "== machinery"
echo "   compilers: host $(gcc -dumpfullversion), cross $(s390x-linux-gnu-gcc -dumpfullversion)"
build_cutil s390x-linux-gnu s390x-linux-gnu-gcc qemu-s390x && build s390x-linux-gnu s390x-linux-gnu-gcc ||
  { echo "FAIL: cannot build for s390x"; exit 1; }
elf=$(file -b "$B/s390x-linux-gnu/mlkem-probe")
case "$elf" in *MSB*S/390*|*MSB*s390*) echo "   ELF: $(echo "$elf" | cut -c1-70)" ;; *) fail "not a big-endian s390x binary: $elf" ;; esac
if "$B/s390x-linux-gnu/mlkem-probe" "$VEC" > /dev/null 2>&1; then
  fail "the s390x binary ran without qemu"
else
  echo "   the s390x binary does not run natively (as it must not)"
fi
[ $status -eq 0 ] || exit 1

echo
echo "== the host (the control)"
build_cutil x86_64-linux-gnu gcc && build x86_64-linux-gnu gcc || { echo "FAIL: cannot build for x86_64"; exit 1; }
run x86_64-linux-gnu x86_64-linux-gnu "" || fail "the host's run failed"
H=$B/x86_64-linux-gnu/probe.out
sed 's/^/   /' "$H"
cmp -s <(grep -v '^sizeof' "$H") <(printf '%s\n' "$PINNED") ||
  { fail "the host did not run the pinned cases"; diff <(printf '%s\n' "$PINNED") <(grep -v '^sizeof' "$H"); }
[ $status -eq 0 ] || exit 1

one() {
  local triple="$1" cc="$2" qemu="$3" desc="$4"
  [ "$triple" = x86_64-linux-gnu ] && return
  printf "\n== %s (%s)\n" "$triple" "$desc"
  if [ "$triple" != s390x-linux-gnu ]; then
    build_cutil "$triple" "$cc" "$qemu" && build "$triple" "$cc" || { fail "$triple: cannot build"; return 1; }
  fi
  if ! run "$triple" "$triple" "$qemu"; then
    fail "$triple: the probe failed"
    grep -v ' 0 failed$' "$B/$triple/probe.out" | head -8
    head -3 "$B/$triple/probe.err"
    return 1
  fi
  if same_as_host "$triple"; then
    echo "   every case passed, identical to the host's; $(grep '^sizeof' "$B/$triple/probe.out")"
  else
    fail "$triple: the output differs from the host's"
    diff <(grep -v '^sizeof' "$H") <(grep -v '^sizeof' "$B/$triple/probe.out") | head -6
  fi
}
xarch_each one || status=1

echo
echo "== the control, on s390x: the probe must fail"
P=$B/plant-src
rm -rf "$P"; mkdir -p "$P"; cp -a "$SECURITY/." "$P/"
anchor='UINT64_C(0x0000000000000001), UINT64_C(0x0000000000008082),'
text=$(cat "$P/src/sha3/sha3.c"; echo x); text=${text%x}
rest=${text//"$anchor"/}
if [ $(( (${#text} - ${#rest}) / ${#anchor} )) -ne 1 ]; then
  fail "the round-constant anchor is not in src/sha3/sha3.c exactly once"
else
  printf '%s' "${text/"$anchor"/UINT64_C(0x0000000000000001), UINT64_C(0x0000000000008083),}" > "$P/src/sha3/sha3.c"
  if cmp -s "$P/src/sha3/sha3.c" "$SECURITY/src/sha3/sha3.c"; then
    fail "the planted copy equals the original"
  elif ! build plant s390x-linux-gnu-gcc "$P" s390x-linux-gnu; then
    fail "the planted build does not compile"
  elif run plant s390x-linux-gnu qemu-s390x; then
    fail "NOT CAUGHT: the probe passed with a wrong round constant"
  else
    echo "   caught: $(grep -v '^sizeof' "$B/plant/probe.out" | grep -vc ' 0 failed$') of 7 files report failures ($(grep -v '^sizeof' "$B/plant/probe.out" | grep -v ' 0 failed$' | head -1))"
  fi
fi

echo
[ $status -eq 0 ] && echo "PASS: every target passed and matches the host, and the plant is caught" || echo "FAIL"
exit $status

#!/bin/bash
#
# Builds cutil's fibers for every foreign target of targets.sh and runs the
# architecture checks under qemu-user.
#
# Run it from the directory that holds libs/ and suite/, in ghoti-xarch for the C
# checks, or in ghoti-xarch-net to run test-fiber.cpp as well:
#
#   podman run --rm -v "$PWD:/work:ro,z" ghoti-xarch-net:sid-gcc16-gtest \
#     bash /work/suite/tools/xarch/fiber.sh
#
# What it does, in order:
#
#   1. Checks the machinery: an aarch64 binary is aarch64 by its ELF header and
#      does not run on this host without qemu.  A cross-architecture result is
#      worthless if the "foreign" binary was quietly the host's.
#   2. Builds fiber.c with cutil's flags and -Werror, and fiber-check.c, for
#      aarch64 and for the host as the control, and runs both: the switch,
#      callee-saved registers, floating-point control state, the guard page and
#      the thread pin.
#   3. Plants the defects and requires the harness to fail at the named check
#      while the unrelated checks still pass.
#   4. The same for i686, s390x, powerpc, powerpc64 and sparc64.
#   5. test-fiber.cpp for each target the image has GoogleTest for.
#   6. The arm with no switch routine, forced: it builds, links and refuses.
#
# What it cannot show: the sanitizers do not run under qemu-user, and qemu-user
# is not the processor.
#
# Exit status 0 only if every build passed its checks and every planted build
# failed them.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/targets.sh"

WORK=/work
SRC=$WORK/libs/cutil
B=${B:-/tmp/xarch-fiber}
# $B is removed below.  Refuse the values that would make that dangerous.
case "$B" in
  ""|/|/tmp|/tmp/|/work|/work/*|"$HOME"|"$HOME"/)
    echo "fiber.sh: refusing B='$B' (it is deleted and recreated)" >&2; exit 2 ;;
esac
case "$B" in
  /*) ;;
  *) echo "fiber.sh: B must be an absolute path, got '$B'" >&2; exit 2 ;;
esac
rm -rf "$B"
mkdir -p "$B/include/ghoti.io/cutil"

# The generated header the Makefile writes: the namespace token and version.
# Same text as the Makefile's libver_gen.h rule, for a branch named xarch.
cat > "$B/include/ghoti.io/cutil/libver_gen.h" <<'EOF'
#ifndef GHOTIIO_CUTIL_LIBVER_GEN_H
#define GHOTIIO_CUTIL_LIBVER_GEN_H
#define GHOTIIO_CUTIL_NAME ghotiio_cutil_xarch
#define GHOTIIO_CUTIL_VERSION "0.0.0-xarch"
#define GHOTIIO_CUTIL_VERSION_MAJOR 0
#define GHOTIIO_CUTIL_VERSION_MINOR 0
#define GHOTIIO_CUTIL_VERSION_PATCH 0
#endif
EOF

# cutil's flags for a library source, so that a
# warning the host compiler does not raise but this one does is a failure.
LIBFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wfatal-errors -std=c17 -O2 -g -fvisibility=hidden -DGHOTIIO_CUTIL_BUILD -I $SRC/include -I $B/include"

status=0
fail() { echo "FAIL: $*"; status=1; }

# build NAME CC [PLANT]  ->  $B/NAME/fiber-check
build() {
  local name=$1 cc=$2 plant=${3:-}
  local d=$B/$name
  mkdir -p "$d"
  local def=""
  [ -n "$plant" ] && def="-DGCU_FIBER_PLANT_$plant"
  for f in fiber allocator error; do
    $cc $LIBFLAGS $def -c "$SRC/src/$f.c" -o "$d/$f.o" || return 1
  done
  $cc -std=gnu17 -O2 -g -Wall -Wextra -Werror -I "$SRC/include" -I "$B/include" \
    -I "$SRC/test" "$HERE/fiber-check.c" "$d"/fiber.o "$d"/allocator.o "$d"/error.o \
    -o "$d/fiber-check" -pthread -lm || return 1
}

# run NAME CC-TRIPLE QEMU  ->  exit status of the harness, output kept
run() {
  local name=$1 triple=$2 qemu=$3
  xarch_run "$triple" "$qemu" "$B/$name/fiber-check" > "$B/$name/out.txt" 2>&1
  return $?
}

echo "== machinery"
cc_a=aarch64-linux-gnu-gcc
build aarch64 $cc_a || { echo "FAIL: cannot build for aarch64"; exit 1; }
elf=$(file -b "$B/aarch64/fiber-check")
case "$elf" in
  *aarch64*|*"ARM aarch64"*) echo "   ELF: $elf" ;;
  *) fail "the aarch64 build is not an aarch64 binary: $elf" ;;
esac
if "$B/aarch64/fiber-check" > /dev/null 2>&1; then
  fail "the aarch64 binary ran WITHOUT qemu: it is not foreign, nothing here means anything"
else
  echo "   the aarch64 binary does not run natively (as it must not)"
fi
[ $status -eq 0 ] || exit 1

echo
echo "== aarch64 under qemu-aarch64"
run aarch64 aarch64-linux-gnu qemu-aarch64; rc=$?
cat "$B/aarch64/out.txt"
[ $rc -eq 0 ] || fail "aarch64: $rc check(s) failed"

echo
echo "== x86_64 on the host (the control)"
build x86_64 gcc || { echo "FAIL: cannot build for x86_64"; exit 1; }
run x86_64 x86_64-linux-gnu ""; rc=$?
cat "$B/x86_64/out.txt"
[ $rc -eq 0 ] || fail "x86_64: $rc check(s) failed"

# planted NAME CC TRIPLE QEMU PLANT EXPECT_FAIL_LINE [REQUIRED_OK_LINE...]
# The planted build must fail EXPECT_FAIL_LINE and must still pass every
# REQUIRED_OK_LINE: a planted build that fails everything (it crashed, or did
# not link) has not shown that the check can tell.
planted() {
  local name=$1 cc=$2 triple=$3 qemu=$4 plant=$5 expect=$6
  shift 6
  build "$name" "$cc" "$plant" || { fail "$name: cannot build with $plant planted"; return; }
  run "$name" "$triple" "$qemu"; local rc=$?
  if [ $rc -eq 0 ]; then
    fail "$name: $plant planted and the harness still passed"
    return
  elif ! grep -q "^FAIL $expect" "$B/$name/out.txt"; then
    echo "   (output)"; sed 's/^/   | /' "$B/$name/out.txt"
    fail "$name: $plant planted; failed, but not at '$expect'"
    return
  fi
  local ok_line
  for ok_line in "$@"; do
    if ! grep -q "^ok   $ok_line" "$B/$name/out.txt"; then
      echo "   (output)"; sed 's/^/   | /' "$B/$name/out.txt"
      fail "$name: $plant planted; '$ok_line' should still pass and did not"
      return
    fi
  done
  echo "   $name: $plant planted -> $rc check(s) fail, including '$expect'"
}

echo
echo "== planted defects, each of which must be caught"
RT="round trip: each leg runs once"
CS="callee-saved registers survive"
RND="rounding: the upward fiber keeps its mode"
planted aarch64-no-fpcr $cc_a aarch64-linux-gnu qemu-aarch64 NO_FPCR \
  "$RND" "$RT" "$CS"
planted aarch64-no-callee-saved $cc_a aarch64-linux-gnu qemu-aarch64 NO_CALLEE_SAVED \
  "$CS" "$RT" "$RND"
planted x86_64-no-mxcsr gcc x86_64-linux-gnu "" NO_MXCSR "$RND" "$RT" "$CS"
planted x86_64-no-x87cw gcc x86_64-linux-gnu "" NO_X87CW "$RND" "$RT" "$CS"
planted x86_64-no-callee-saved gcc x86_64-linux-gnu "" NO_CALLEE_SAVED \
  "$CS" "$RT" "$RND"

# The other processors: the harness must pass, and each defect must be caught
# at the named check.
echo
echo "== the other targets under qemu"
other_one() {
  local triple=$1 cc=$2 qemu=$3
  case "$triple" in x86_64-linux-gnu|aarch64-linux-gnu) return ;; esac
  command -v "$cc" >/dev/null 2>&1 || { fail "$triple: no compiler"; return 1; }
  local name=${triple%%-*}
  build "$name" "$cc" || { fail "$triple: cannot build"; return 1; }
  run "$name" "$triple" "$qemu"; local rc=$?
  echo "-- $name"; sed 's/^/   /' "$B/$name/out.txt"
  [ $rc -eq 0 ] || { fail "$name: $rc check(s) failed"; return 1; }
  case "$name" in
    i686)
      planted $name-no-mxcsr $cc $triple $qemu NO_MXCSR "$RND" "$RT" "$CS"
      planted $name-no-x87cw $cc $triple $qemu NO_X87CW "$RND" "$RT" "$CS" ;;
    *)
      planted $name-no-fpcontrol $cc $triple $qemu NO_FPCONTROL "$RND" "$RT" "$CS" ;;
  esac
  case "$name" in
    sparc64)
      # Without the window flush the program dies before it can name a check,
      # so only the failure itself is required.
      build sparc64-no-flush "$cc" NO_CALLEE_SAVED || { fail "sparc64: cannot build"; return 1; }
      if run sparc64-no-flush "$triple" "$qemu"; then
        fail "sparc64: the windows were not flushed and the harness still passed"
      else
        echo "   sparc64-no-flush: the harness fails (a crash, not a named check)"
      fi ;;
    *)
      planted $name-no-callee-saved $cc $triple $qemu NO_CALLEE_SAVED "$CS" "$RT" "$RND" ;;
  esac
  case "$name" in
    powerpc64) planted $name-no-vmx $cc $triple $qemu NO_VMX "$CS" "$RT" "$RND" ;;
    powerpc)
      # qemu's default 32-bit processor has no AltiVec; a G4 has.
      QEMU_CPU=7400 run powerpc "$triple" "$qemu" || fail "powerpc with AltiVec: checks failed"
      grep -q "vector registers checked" "$B/powerpc/out.txt" ||
        fail "powerpc: the AltiVec arm did not run"
      QEMU_CPU=7400 planted $name-no-vmx $cc $triple $qemu NO_VMX "$CS" "$RT" "$RND" ;;
  esac
}
xarch_each other_one

# The full C++ tests, where the image has a C++ compiler and GoogleTest for the
# target (ghoti-xarch-net).  Two tests are left out: qemu-user does not enforce
# the address-space limit one sets, and on 32-bit targets an inaccessible region
# of its own can adjoin the guard page the other reads.
echo
echo "== test-fiber.cpp, where this image can build it"
FULL_EXPECT=23
full_one() {
  local triple=$1 cc=$2 qemu=$3
  local name=${triple%%-*}
  local gtest=/opt/$name/lib/libgtest.a
  [ -f "$gtest" ] || { echo "   $name: not run (no GoogleTest for it here)"; return 0; }
  local d=$B/$name
  [ -f "$d/fiber.o" ] || build "$name" "$cc" || { fail "$name: cannot build"; return 1; }
  ${cc%gcc}g++ -pedantic-errors -Wall -Wextra -Werror -std=c++20 -O2 -g -DGHOTIIO_CUTIL_STATIC \
    -I "$SRC/include" -I "$B/include" -I "$SRC/test" \
    -I /usr/src/googletest/googletest/include "$SRC/test/test-fiber.cpp" \
    "$d"/fiber.o "$d"/allocator.o "$d"/error.o "$gtest" -o "$d/test-fiber" -pthread -lm ||
    { fail "$name: test-fiber.cpp does not build"; return 1; }
  xarch_run "$triple" "$qemu" "$d/test-fiber" --gtest_brief=1 \
    '--gtest_filter=-Fiber.AFailedStackMapping*:Fiber.EveryStackHasOne*' \
    > "$d/full.txt" 2>&1
  local rc=$?
  local ran=$(grep -Eo '[0-9]+ tests from .* ran' "$d/full.txt" | grep -Eo '^[0-9]+')
  if [ $rc -ne 0 ] || [ "$ran" != $FULL_EXPECT ]; then
    sed 's/^/   | /' "$d/full.txt"
    fail "$name: test-fiber exited $rc having run ${ran:-no} tests, not $FULL_EXPECT"
    return 1
  fi
  echo "   $name: $ran tests run, $(grep -Eo '\[  PASSED  \] [0-9]+' "$d/full.txt" | grep -Eo '[0-9]+$') passed"
}
xarch_each full_one

# The arm that refuses still has to build, link and refuse.  Every target here
# has a switch now, so it is forced.
echo
echo "== the arm with no switch routine, forced: build, link, refuse"
d=$B/unsupported; mkdir -p "$d"
for f in fiber allocator error; do
  gcc $LIBFLAGS -DGCU_FIBER_FORCE_UNSUPPORTED -c "$SRC/src/$f.c" -o "$d/$f.o" ||
    fail "forced unsupported: $f.c does not build"
done
gcc -std=gnu17 -O2 -Wall -Wextra -Werror -DGCU_FIBER_FORCE_UNSUPPORTED \
  -I "$SRC/include" -I "$B/include" "$HERE/fiber-unsupported.c" \
  "$d"/fiber.o "$d"/allocator.o "$d"/error.o -o "$d/check" ||
  fail "forced unsupported: does not link"
out=$("$d/check" 2>&1) || fail "forced unsupported: $out"
echo "   $out"

echo
if [ $status -eq 0 ]; then
  echo "fiber.sh: PASS - every target passes, each planted defect is caught, the forced refusal refuses"
else
  echo "fiber.sh: FAIL"
fi
exit $status

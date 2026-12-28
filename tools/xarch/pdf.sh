#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The pdf library's test programs and its fuzz-corpus replay for a foreign target, run under
# qemu-user.
#
#   pdf.sh aarch64    AArch64 (64-bit, little-endian)
#   pdf.sh i686       32-bit x86 (32-bit size_t)
#   pdf.sh s390x      s390x (64-bit, BIG-endian): the image of Containerfile.text-be
#
# In the image of Containerfile.text (Containerfile.text-be for s390x), with the suite's checkout at
# /work (read-only) and a scratch directory at /scratch.  PDF_LIB=pdf-scene tests that library
# instead, building pdf and what else it needs first:
#
#   podman run --rm -v "$PWD:/work:ro,z" -v /tmp/xpdf:/scratch:z \
#     ghoti-xarch-text:deb13-gxx14-gtest-main-locales bash /work/suite/tools/xarch/pdf.sh i686
#
# Builds pdf's dependencies and pdf for the target into a prefix in the scratch directory, checks
# that what it built is a binary of the target, and runs every test program and the replay.  Exit
# status 0 only if everything built and passed; a program that passes no tests is a failure.
set -u
set -o pipefail

ARCH="${1:-}"
case "$ARCH" in
  aarch64) TRIPLE=aarch64-linux-gnu; QEMU=qemu-aarch64; MACHINE=AArch64 ;;
  i686)    TRIPLE=i686-linux-gnu;    QEMU=qemu-i386;    MACHINE="Intel 80386" ;;
  s390x)   TRIPLE=s390x-linux-gnu;   QEMU=qemu-s390x;   MACHINE="IBM S/390" ;;
  *) echo "usage: pdf.sh aarch64|i686|s390x" >&2; exit 2 ;;
esac
SYSROOT=/usr/$TRIPLE
WORK="${WORK:-/work}"
S="${SCRATCH:-/scratch}/$ARCH"
JOBS="${JOBS:-$(nproc)}"
TMO="${PDF_XARCH_TIMEOUT:-3600}"
P="$S/prefix"
SRC="$S/src"
mkdir -p "$P" "$SRC" "$S/shim"
LIB="${PDF_LIB:-pdf}"
STACK="cutil security unicode certificate chron compress math regex url text markup pdf"
case "$LIB" in
  pdf) ;;
  pdf-scene) STACK="$STACK color image shape-geometry shape-scene shape-cpu font pdf-scene" ;;
  *) echo "pdf.sh: PDF_LIB must be pdf or pdf-scene" >&2; exit 2 ;;
esac

fail() { printf '\npdf.sh: FAIL: %s\n' "$*" >&2; exit 1; }

for t in ar ranlib nm objdump readelf strip objcopy; do
  ln -sf "$(command -v $TRIPLE-$t)" "$S/shim/$t"
done
export PATH="$S/shim:$PATH"
CROSS=(CC=$TRIPLE-gcc CXX=$TRIPLE-g++)
export PKG_CONFIG_PATH="$P/share/pkgconfig:/opt/$ARCH/lib/pkgconfig"

elf_ok() { readelf -h "$1" 2>/dev/null | grep -q "Machine:.*$MACHINE"; }
mk() { local lib="$1"; shift; make -C "$SRC/$lib" "${CROSS[@]}" PREFIX="$P" "$@"; }

printf '=== Building for %s into %s\n' "$ARCH" "$P"
$TRIPLE-gcc --version | head -1
for lib in $STACK; do
  mkdir -p "$SRC/$lib"
  rsync -a --delete --exclude build --exclude docs --exclude .git --exclude third_party \
    "$WORK/libs/$lib/" "$SRC/$lib/"
  if [ "$lib" = cutil ]; then
    apps="$SRC/cutil/build/linux/release/apps"
    inc="$SRC/cutil/build/linux/release/include/ghoti.io/cutil"
    mk cutil build/linux/release/apps/float_identifier >/dev/null 2>&1 || fail "cutil: float_identifier did not build"
    f32=$($QEMU -L "$SYSROOT" "$apps/float_identifier" 32) || fail "float_identifier 32 failed"
    f64=$($QEMU -L "$SYSROOT" "$apps/float_identifier" 64) || fail "float_identifier 64 failed"
    mkdir -p "$inc"
    sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" "$SRC/cutil/src/float.h.template" > "$inc/float.h"
  fi
  { mk "$lib" -j"$JOBS" all && mk "$lib" install; } > "$S/build-$lib.log" 2>&1 \
    || { tail -30 "$S/build-$lib.log" >&2; fail "$lib did not build ($S/build-$lib.log)"; }
  printf '  %s\n' "$lib"
done

names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C "$SRC/$LIB" -f Makefile -f - "${CROSS[@]}" PREFIX="$P" print-TEST_NAMES 2>/dev/null)
[ -n "$names" ] || fail "no test programs named"
targets=(build/linux/release/apps/fuzz/replay_core)
for n in $names; do targets+=("build/linux/release/apps/$n"); done
mk "$LIB" -k -j"$JOBS" "${targets[@]}" > "$S/build-tests.log" 2>&1 \
  || { grep -a -E " error|Error [0-9]" "$S/build-tests.log" | head -40 >&2; fail "the test programs did not build ($S/build-tests.log)"; }

printf '=== Running (%s)\n' "$ARCH"
dir="$SRC/$LIB/build/linux/release/apps"
run() { (cd "$SRC/$LIB" && timeout -k 10 "$TMO" $QEMU -L "$SYSROOT" -E LD_LIBRARY_PATH="$P/lib/ghoti.io:$dir" "$@" 2>&1); }
fails=(); total=0
for n in $names; do
  elf_ok "$dir/$n" || fail "$dir/$n is not a $ARCH binary"
  out=$(run "$dir/$n"); rc=$?
  passed=$(printf '%s\n' "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) test.*/\1/p' | tail -1); passed=${passed:-0}
  if [ $rc -ne 0 ] || [ "$passed" -eq 0 ]; then
    printf '%s\n' "$out" | grep -a -B8 -A2 'Failure\|FAILED' | head -40
    fails+=("$n: exit $rc, $passed passed")
  fi
  total=$((total + passed))
  printf '  %-20s %5s passed  exit %s\n' "$n" "$passed" "$rc"
  printf '%s\n' "$out" | grep -a '^\[  SKIPPED \] [A-Za-z]' | sed 's/^/    /'
done
elf_ok "$dir/fuzz/replay_core" || fail "the replay is not a $ARCH binary"
inputs=$(cd "$SRC/$LIB" && find tests/fuzz/corpus/core -type f | sort)
out=$(run "$dir/fuzz/replay_core" $inputs); rc=$?
printf '  %s\n' "$(printf '%s\n' "$out" | tail -1)"
[ $rc -eq 0 ] || fails+=("replay: exit $rc")

printf '\n%s test programs passed %s tests on %s\n' "$(wc -w <<<"$names")" "$total" "$ARCH"
if [ ${#fails[@]} -gt 0 ]; then
  printf 'FAILURES (%s):\n' "${#fails[@]}"
  printf '  %s\n' "${fails[@]}"
  exit 1
fi
echo "pdf.sh $ARCH: ok"

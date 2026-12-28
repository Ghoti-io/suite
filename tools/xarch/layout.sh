#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The layout stack's cross-target gate: the unit tests of layout-inline and of layout, and layout's corpus answers
# scored against the recordings committed from the browsers, for a foreign target, run under qemu-user.
#
#   layout.sh aarch64      AArch64 (64-bit, little-endian), qemu-aarch64
#   layout.sh i686         32-bit x86 (32-bit size_t), qemu-i386
#   layout.sh s390x        s390x (64-bit, BIG-endian), qemu-s390x: the image of Containerfile.text-be
#
# In the image of Containerfile.text (aarch64, i686) or Containerfile.text-be (s390x), with the checkout mounted at /work
# (read-only) and a scratch directory at /scratch:
#
#   podman run --rm -v "$PWD:/work:ro,z" -v /tmp/xlayout:/scratch:z \
#     ghoti-xarch-text:deb13-gxx14-gtest-main-locales bash /work/suite/tools/xarch/layout.sh i686
#
# The checkout must hold what the two libraries' fetch scripts put in third_party/ (tools/*/fetch.sh in libs/layout and
# libs/layout-inline): the images have no network tools.
#
# What it does: checks that a binary of the target is a binary of the target (ELF header, by two readers) before it
# runs one; builds the libraries under layout, and layout, for the target into a prefix of its own in the scratch
# directory (cutil's float.h is made by running its generator under qemu); runs every unit test program of
# layout-inline and of layout (LAYOUT_XARCH_TESTS selects by name, default all); runs layout's corpus answers program
# and scores what it writes with tools/corpus/corpus.py, which fails on any value that is not the committed one or a
# ruled one (the values are whole layout units, so a target that computed differently is a wrong answer), and requires
# that nothing is unanswered or undetermined and that the refused cases are exactly LAYOUT_XARCH_REFUSED; on i686 also
# runs both libraries' no-x87 gate.  The corpus gate is then shown to fail: an answer with one number changed must be
# refused.  A program that passes no tests is a failure.  Exit status: 0 only if everything built and passed.
set -u
set -o pipefail

ARCH="${1:-}"
case "$ARCH" in
  aarch64) TRIPLE=aarch64-linux-gnu; QEMU=qemu-aarch64; SYSROOT=/usr/aarch64-linux-gnu; WORD=64; ENDIAN=little ;;
  i686)    TRIPLE=i686-linux-gnu;    QEMU=qemu-i386;    SYSROOT=/usr/i686-linux-gnu;    WORD=32; ENDIAN=little ;;
  s390x)   TRIPLE=s390x-linux-gnu;   QEMU=qemu-s390x;   SYSROOT=/usr/s390x-linux-gnu;   WORD=64; ENDIAN=big ;;
  *) echo "usage: layout.sh aarch64|i686|s390x" >&2; exit 2 ;;
esac
WORK="${WORK:-/work}"
S="${SCRATCH:-/scratch}/layout-$ARCH"
JOBS="${JOBS:-$(nproc)}"
FILTER="${LAYOUT_XARCH_TESTS:-^test}"
TMO="${LAYOUT_XARCH_TIMEOUT:-3600}"
REFUSED="${LAYOUT_XARCH_REFUSED:-br-clear}"
P="$S/prefix"
SRC="$S/src"
mkdir -p "$P" "$SRC" "$S/shim"
# suite/libraries.txt order, up to layout.
STACK="cutil security unicode chron regex url math text compress color markup image shape-geometry shape-scene shape-cpu font layout-inline layout"

fail() { printf '\nlayout.sh: FAIL: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
heading() { printf '\n=== %s ===\n' "$*"; }

for t in ar ranlib nm objdump readelf strip objcopy; do
  ln -sf "$(command -v $TRIPLE-$t)" "$S/shim/$t"
done
export PATH="$S/shim:$PATH"
# A 32-bit x86 target computes a double in SSE, not in the x87 stack, whose 80-bit registers round a sum twice (the flags the
# other cross gates take from xarch_fp_cflags in targets.sh); the makefile adds them only for a native 32-bit build.
FPFLAGS=""
[ "$ARCH" = i686 ] && FPFLAGS="-msse2 -mfpmath=sse"
CROSS=(CC=$TRIPLE-gcc CXX=$TRIPLE-g++ "ARCH_FP_FLAGS=$FPFLAGS")
export PKG_CONFIG_PATH="$P/share/pkgconfig:/opt/$ARCH/lib/pkgconfig"

elf_ok() { # path
  local re fe
  re=$(readelf -h "$1" 2>/dev/null | sed -n 's/^ *Machine: *//p')
  fe=$(file -b "$1")
  case "$ARCH" in
    aarch64) [[ "$re" == *AArch64* && "$fe" == *"ARM aarch64"* ]] ;;
    i686)    [[ "$re" == *"Intel 80386"* && "$fe" == *"Intel i386"* ]] ;;
    s390x)   [[ "$re" == *"IBM S/390"* && "$fe" == *"IBM S/390"* && "$fe" == *"MSB"* ]] ;;
  esac
}

# Bounded run of a target program under qemu.
run_q() { timeout -k 10 "$TMO" "$QEMU" -L "$SYSROOT" -E "LD_LIBRARY_PATH=$P/lib/ghoti.io:$LIBDIR" "$@"; }

mk() { local lib="$1"; shift; make -C "$SRC/$lib" "${CROSS[@]}" PREFIX="$P" "$@"; }

heading "Machinery ($ARCH)"
cat > "$S/probe.c" <<'EOP'
#include <stdio.h>
#include <stdint.h>
int main(void) { printf("%u %u\n", (unsigned)sizeof(void *), (unsigned)sizeof(size_t)); return 0; }
EOP
$TRIPLE-gcc -o "$S/probe" "$S/probe.c" || fail "the cross compiler does not compile"
elf_ok "$S/probe" || fail "the probe is not a $ARCH binary"
got=$($QEMU -L "$SYSROOT" "$S/probe") || fail "qemu does not run the $ARCH probe"
[ "$got" = "$((WORD / 8)) $((WORD / 8))" ] || fail "the probe says pointer/size_t are '$got' bytes, not $((WORD / 8))"
if "$S/probe" >/dev/null 2>&1; then fail "the $ARCH probe ran without qemu: it is not foreign"; fi
say "  probe: $ARCH ELF, $ENDIAN-endian, size_t is $((WORD / 8)) bytes under $QEMU, and does not run without it"

heading "Building the stack for $ARCH into $P"
for lib in $STACK; do
  mkdir -p "$SRC/$lib"
  rsync -a --exclude build --exclude docs --exclude .git --exclude 'tests/fuzz/corpus/*/*' \
    --include='*/' "$WORK/libs/$lib/" "$SRC/$lib/"
done
LIBDIR=""
for lib in $STACK; do
  say "-- $lib"
  if [ "$lib" = cutil ]; then
    apps="$SRC/cutil/build/linux/release/apps"
    inc="$SRC/cutil/build/linux/release/include/ghoti.io/cutil"
    mk cutil build/linux/release/apps/float_identifier >/dev/null 2>&1 || fail "cutil: float_identifier did not build"
    elf_ok "$apps/float_identifier" || fail "float_identifier is not a $ARCH binary"
    f32=$($QEMU -L "$SYSROOT" "$apps/float_identifier" 32) || fail "float_identifier 32 failed"
    f64=$($QEMU -L "$SYSROOT" "$apps/float_identifier" 64) || fail "float_identifier 64 failed"
    mkdir -p "$inc"
    sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" "$SRC/cutil/src/float.h.template" > "$inc/float.h"
    say "  cutil float.h: $f32 / $f64"
  fi
  mk "$lib" -j"$JOBS" all > "$S/build-$lib.log" 2>&1 || { tail -30 "$S/build-$lib.log" >&2; fail "$lib did not build ($S/build-$lib.log)"; }
  mk "$lib" install >> "$S/build-$lib.log" 2>&1 || { tail -30 "$S/build-$lib.log" >&2; fail "$lib did not install"; }
done
n=0
for so in "$P"/lib/ghoti.io/*.so.*.*.*; do elf_ok "$so" || fail "$so is not a $ARCH object"; n=$((n + 1)); done
[ "$n" -gt 0 ] || fail "the prefix holds no libraries; the check measured nothing"
say "  $n installed libraries, each a $ARCH object"

APPS="build/linux/release/apps"
fails=(); total=0; ran=0; skips=()
for lib in layout-inline layout; do
  heading "Building $lib's test programs ($ARCH)"
  names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C "$SRC/$lib" -f Makefile -f - "${CROSS[@]}" PREFIX="$P" print-TEST_NAMES 2>/dev/null)
  sel=$(tr ' ' '\n' <<<"$names" | grep -E "$FILTER" | sort)
  [ -n "$sel" ] || fail "$lib: no test program matches $FILTER"
  say "  $(wc -w <<<"$sel") programs: $(tr '\n' ' ' <<<"$sel")"
  targets=()
  for n in $sel; do targets+=("$APPS/$n"); done
  [ "$lib" = layout ] && targets+=("$APPS/tools/answers")
  mk "$lib" -k -j"$JOBS" "${targets[@]}" > "$S/build-tests-$lib.log" 2>&1 || { grep -a -E " error|Error [0-9]" "$S/build-tests-$lib.log" | head -40 >&2; fail "$lib's test programs did not build ($S/build-tests-$lib.log)"; }
  LIBDIR="$SRC/$lib/$APPS"

  heading "Running $lib's unit tests ($ARCH)"
  for n in $sel; do
    bin="$LIBDIR/$n"
    [ -x "$bin" ] || { fails+=("$lib $n: not built"); continue; }
    elf_ok "$bin" || fail "$bin is not a $ARCH binary: refusing to run it as one"
    start=$(date +%s)
    out=$(cd "$SRC/$lib" && run_q "$bin" 2>&1)
    rc=$?
    secs=$(( $(date +%s) - start ))
    passed=$(printf '%s\n' "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) test.*/\1/p' | tail -1); passed=${passed:-0}
    if [ $rc -ne 0 ]; then
      printf '%s\n' "$out" | grep -B3 -A12 -m12 -E 'Failure$|FAILED' >&2
      printf '%s\n' "$out" | tail -15 >&2
      fails+=("$lib $n: exit $rc after ${secs}s")
      printf '  %-28s FAILED (exit %s, %ss)\n' "$n" "$rc" "$secs"
      continue
    fi
    if [ "$passed" -eq 0 ]; then fails+=("$lib $n: exit 0 having passed no tests"); printf '  %-28s PASSED NOTHING\n' "$n"; continue; fi
    total=$((total + passed)); ran=$((ran + 1))
    while IFS= read -r line; do skips+=("$lib $n: ${line#\[  SKIPPED \] }"); done < <(printf '%s\n' "$out" | grep -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$')
    printf '  %-28s %5s passed  %5ss\n' "$n" "$passed" "$secs"
  done
  if [ "$ARCH" = i686 ]; then
    mk "$lib" check-no-x87 > "$S/no-x87-$lib.log" 2>&1 || { tail -20 "$S/no-x87-$lib.log" >&2; fails+=("$lib: check-no-x87"); }
    tail -1 "$S/no-x87-$lib.log"
  fi
done
say ""
say "$ran programs, $total tests passed on $ARCH; ${#skips[@]} skipped:"
for s in "${skips[@]+"${skips[@]}"}"; do say "  - $s"; done

heading "layout's corpus answers against the committed recordings ($ARCH)"
L="$SRC/layout"
answers="$L/$APPS/tools/answers"
[ -x "$answers" ] || fail "the corpus answers program was not built"
elf_ok "$answers" || fail "answers is not a $ARCH binary"
rm -rf "$S/corpus-images"
( cd "$L" && python3 tools/corpus/images.py "$S/corpus-images" ) || fail "the corpus images were not written"
bars=$(cd "$L" && python3 tools/corpus/corpus.py scrollbars) || fail "the recordings give no scrollbar thicknesses"
LIBDIR="$L/$APPS"
# shellcheck disable=SC2086
( cd "$L" && run_q "$answers" tools/fonts/FONTS third_party/fonts tools/corpus/cases "$S/corpus-images" $bars > "$S/answers.jsonl" ) \
  || fail "the answers program failed on $ARCH"
if out=$(cd "$L" && python3 tools/corpus/corpus.py check --answers "$S/answers.jsonl" 2>&1); then
  printf '%s\n' "$out" | grep -E '^corpus:|^  refused:' | sed 's/^/  /'
  printf '%s\n' "$out" | grep -qE '^corpus: [0-9]+ of [0-9]+ cases determined-correct \(0 wrong, [0-9]+ refused, 0 unanswered, 0 undetermined\)' \
    || fails+=("corpus: a case is unanswered or undetermined on $ARCH")
  got=$(printf '%s\n' "$out" | sed -n 's/^  refused: \([^ ]*\) .*/\1/p' | sort | tr '\n' ' ' | sed 's/ $//')
  [ "$got" = "$REFUSED" ] || fails+=("corpus: refused on $ARCH: '$got', expected '$REFUSED'")
else
  printf '%s\n' "$out" | tail -20 >&2
  fails+=("corpus: a wrong answer on $ARCH")
fi
# The corpus gate shown to fail: one number of an answer changed must be refused.
python3 - "$S/answers.jsonl" "$S/answers-planted.jsonl" <<'EOP' || fail "could not plant a changed answer"
import json, sys
lines = open(sys.argv[1]).read().splitlines()
for i, line in enumerate(lines):
    a = json.loads(line) if line and not line.startswith('#') else None
    if a and 'chromium' in a and a['chromium'].get('boxes'):
        # In both engines' environments: a value one engine alone has wrong is "undetermined" where they differ.
        for engine in ('chromium', 'firefox'):
            a[engine]['boxes'][0][3] += 640
        lines[i] = json.dumps(a)
        break
else:
    raise SystemExit('no answer with a box')
open(sys.argv[2], 'w').write('\n'.join(lines) + '\n')
EOP
if (cd "$L" && python3 tools/corpus/corpus.py check --answers "$S/answers-planted.jsonl" > "$S/planted.out" 2>&1); then
  fails+=("the corpus check passed with a changed answer: it checks nothing on $ARCH")
else
  say "  ok    an answer with one number changed is refused"
fi

if [ ${#fails[@]} -gt 0 ]; then
  say ""; say "FAILURES (${#fails[@]}):"
  for f in "${fails[@]}"; do say "  $f"; done
  exit 1
fi
say ""
say "layout.sh: OK on $ARCH"

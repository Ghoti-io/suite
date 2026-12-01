#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The image library's cross-target gate: every test program of image, built for a foreign target with the cross GCC
# 16 of Containerfile.archive and run under qemu-user.
#
#   image.sh i686       32-bit x86 (32-bit size_t, little-endian), qemu-i386
#   image.sh s390x      s390x (64-bit, BIG-endian), qemu-s390x
#   image.sh powerpc    32-bit PowerPC (BIG-endian), qemu-ppc
#   image.sh sparc64    SPARC64 (64-bit, BIG-endian, strict alignment), qemu-sparc64
#
# In the image of Containerfile.archive, with the checkout mounted at /work (read-only; libs/ beside suite/, image's
# fetched and generated test inputs present: `make test-inputs` was run in it) and a scratch directory at /scratch:
#
#   podman run --rm -v "$PWD:/work:ro,z" -v /tmp/ximage:/scratch:z \
#     ghoti-xarch-archive:sid-gcc16-gtest bash /work/suite/tools/xarch/image.sh s390x
#
# What it does: checks that a binary of the target is a binary of the target (ELF header, by two readers) before it
# runs one; builds cutil, security, compress, math and color for the target into a prefix in the scratch directory (cutil's
# float.h is made by running its generator under qemu), then image's library and every test program
# (IMAGE_XARCH_TESTS selects by name, default all) with image's own Makefile, and runs each program from the library's
# directory.  The library's hardening is read back from the built object (RELRO, BIND_NOW, the stack canary).
#
# A comma-decimal locale in the target's byte order is made with the host's localedef (IMAGE_XARCH_LOCPATH names one made
# elsewhere when the image has no charmaps).
#
# What it cannot run here: the comparisons against the pinned reference decoders need a container engine, and this
# image has none, so GIMG_ORACLE_REQUIRED=0 turns each reference's sentinel into a skip, and the Python verifiers of
# `make test` (which read the written files back with outside decoders) are not run.  Every skip is listed by name.
# A program that passes no tests is a failure, and a failure does not stop the others.  Exit status: 0 only if
# everything built and every program passed.
#
# IMAGE_XARCH_STAGE=1 builds and checks the same way and then runs nothing: it leaves, in the scratch directory, what
# image-host.sh needs to run every program and every verifier on a machine that has the container engine but neither
# the cross compiler nor qemu - this image's qemu (statically linked), the target's sysroot, the locale, and the
# SHA-256 of every program, tool and library it built.  Mount the scratch directory at the path the other machine
# will see it at (SCRATCH=that path): the programs carry absolute paths to their data and an rpath to the prefix.
set -u
set -o pipefail

ARCH="${1:-}"
case "$ARCH" in
  i686)    TRIPLE=i686-linux-gnu;    QEMU=qemu-i386;    WORD=32; ENDIAN=little ;;
  s390x)   TRIPLE=s390x-linux-gnu;   QEMU=qemu-s390x;   WORD=64; ENDIAN=big ;;
  powerpc) TRIPLE=powerpc-linux-gnu; QEMU=qemu-ppc;     WORD=32; ENDIAN=big ;;
  sparc64) TRIPLE=sparc64-linux-gnu; QEMU=qemu-sparc64; WORD=64; ENDIAN=big ;;
  *) echo "usage: image.sh i686|s390x|powerpc|sparc64" >&2; exit 2 ;;
esac
SYSROOT=/usr/$TRIPLE
WORK="${WORK:-/work}"
S="${SCRATCH:-/scratch}/image-$ARCH"
JOBS="${JOBS:-$(nproc)}"
FILTER="${IMAGE_XARCH_TESTS:-^test}"
STAGE="${IMAGE_XARCH_STAGE:-0}"
TMO="${IMAGE_XARCH_TIMEOUT:-5400}"
P="$S/prefix"
SRC="$S/src"
mkdir -p "$P" "$SRC" "$S/shim" "$S/logs"
# suite/libraries.txt order, up to image.
STACK="cutil security compress math color image"

fail() { printf '\nimage.sh: FAIL: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
heading() { printf '\n=== %s ===\n' "$*"; }

for t in ar ranlib nm objdump readelf strip objcopy; do
  ln -sf "$(command -v $TRIPLE-$t)" "$S/shim/$t"
done
export PATH="$S/shim:$PATH"
CROSS=(CC=$TRIPLE-gcc CXX=$TRIPLE-g++)
export PKG_CONFIG_PATH="$P/share/pkgconfig:/opt/$ARCH/lib/pkgconfig"

elf_ok() { # path
  local re fe
  re=$(readelf -h "$1" 2>/dev/null | sed -n 's/^ *Machine: *//p')
  fe=$(file -b "$1")
  case "$ARCH" in
    i686)    [[ "$re" == *"Intel 80386"* && "$fe" == *"Intel i386"* ]] ;;
    s390x)   [[ "$re" == *"IBM S/390"* && "$fe" == *"IBM S/390"* && "$fe" == *"MSB"* ]] ;;
    powerpc) [[ "$re" == *"PowerPC"* && "$re" != *"PowerPC64"* && "$fe" == *"PowerPC"* && "$fe" == *"MSB"* ]] ;;
    # readelf names the machine "Sparc v9" (binutils' spelling), file "SPARC V9".
    sparc64) [[ ( "$re" == *"Sparc v9"* || "$re" == *"SPARC v9"* ) && "$fe" == *"SPARC V9"* && "$fe" == *"MSB"* ]] ;;
  esac
}

# A comma-decimal locale for the tests that check output does not follow LC_NUMERIC (test_icc_synthesis.cpp); they
# fail, not skip, without one. A target under emulation cannot run localedef, and the test's own call of it runs the
# host's, which writes the host's byte order. So it is made here with the host's localedef in the target's byte order,
# and handed to the programs as LOCPATH. localedef needs glibc's charmaps (the locales package); in an image without
# them IMAGE_XARCH_LOCPATH names a directory holding a de_DE.UTF-8 made elsewhere in this target's byte order.
LOC="${IMAGE_XARCH_LOCPATH:-$S/locale}"
mkdir -p "$LOC"
if [ ! -e "$LOC/de_DE.UTF-8/LC_NUMERIC" ] && command -v localedef >/dev/null 2>&1; then
  env -u LD_PRELOAD -u LD_LIBRARY_PATH localedef -c "--$ENDIAN-endian" -i de_DE -f UTF-8 "$LOC/de_DE.UTF-8" > "$S/logs/localedef.log" 2>&1
fi
[ -e "$LOC/de_DE.UTF-8/LC_NUMERIC" ] || say "image.sh: no de_DE.UTF-8 locale in $LOC: the tests that need a comma locale will fail (IMAGE_XARCH_LOCPATH)"

# Bounded run of a target program under qemu.
run_q() { timeout -k 10 "$TMO" "$QEMU" -L "$SYSROOT" -E "LD_LIBRARY_PATH=$P/lib/ghoti.io:$LIBDIR" -E "LOCPATH=$LOC" "$@"; }

mk() { local lib="$1"; shift; make -C "$SRC/$lib" "${CROSS[@]}" PREFIX="$P" "$@"; }

heading "Machinery ($ARCH)"
$TRIPLE-gcc --version | head -1
$TRIPLE-g++ --version | head -1
cat > "$S/probe.c" <<'EOP'
#include <stdio.h>
#include <stdint.h>
int main(void) {
  union { uint32_t u; unsigned char b[4]; } x = { 0x01020304u };
  printf("%u %u %s\n", (unsigned)sizeof(void *), (unsigned)sizeof(size_t), x.b[0] == 1 ? "big" : "little");
  return 0;
}
EOP
$TRIPLE-gcc -o "$S/probe" "$S/probe.c" || fail "the cross compiler does not compile"
elf_ok "$S/probe" || fail "the probe is not a $ARCH binary"
got=$($QEMU -L "$SYSROOT" "$S/probe") || fail "qemu does not run the $ARCH probe"
[ "$got" = "$((WORD / 8)) $((WORD / 8)) $ENDIAN" ] || fail "the probe says '$got', not '$((WORD / 8)) $((WORD / 8)) $ENDIAN'"
if "$S/probe" >/dev/null 2>&1; then fail "the $ARCH probe ran without qemu: it is not foreign"; fi
say "  probe: $ARCH ELF, $ENDIAN-endian, size_t is $((WORD / 8)) bytes under $QEMU, and does not run without it"

heading "Building the stack for $ARCH into $P"
for lib in $STACK; do
  mkdir -p "$SRC/$lib"
  # /build, anchored: a bare "build" also drops image's tests/tools/*/build, the oracle tools test-inputs made.
  rsync -a --exclude /build --exclude .git "$WORK/libs/$lib/" "$SRC/$lib/" || fail "could not copy $lib"
done
[ -d "$SRC/image/tests/data/tiff-corpus" ] && [ -f "$SRC/image/third_party/rfc6386/rfc6386.txt" ] \
  || fail "image's test inputs are not in the checkout: run make test-inputs in it first"
LIBDIR=""
for lib in $STACK; do
  [ "$lib" = image ] && break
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
  mk "$lib" -j"$JOBS" all > "$S/logs/build-$lib.log" 2>&1 || { tail -30 "$S/logs/build-$lib.log" >&2; fail "$lib did not build"; }
  mk "$lib" install >> "$S/logs/build-$lib.log" 2>&1 || { tail -30 "$S/logs/build-$lib.log" >&2; fail "$lib did not install"; }
done
n=0
for so in "$P"/lib/ghoti.io/*.so.*.*.*; do elf_ok "$so" || fail "$so is not a $ARCH object"; n=$((n + 1)); done
[ "$n" -eq 5 ] || fail "the prefix holds $n libraries, not the 5 image depends on"
say "  $n installed libraries, each a $ARCH object"

heading "Building image and its test programs for $ARCH"
names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C "$SRC/image" -f Makefile -f - "${CROSS[@]}" PREFIX="$P" print-TEST_NAMES 2>/dev/null)
sel=$(tr ' ' '\n' <<<"$names" | grep -E "$FILTER" | sort)
[ -n "$sel" ] || fail "no test program matches $FILTER"
nsel=$(wc -w <<<"$sel")
say "  $nsel programs"
APPS="build/linux/release/apps"
targets=(all)
for t in $sel; do targets+=("$APPS/$t"); done
mk image -k -j"$JOBS" "${targets[@]}" > "$S/logs/build-image.log" 2>&1; brc=$?
grep -c 'warning:' "$S/logs/build-image.log" | sed 's/^/  warnings: /'
if [ $brc -ne 0 ]; then grep -a -E -B2 -A8 " error|Error [0-9]" "$S/logs/build-image.log" | head -60 >&2; fi
LIBDIR="$SRC/image/$APPS"
so=$(ls "$LIBDIR"/libghoti.io-image-*.so.*.*.* 2>/dev/null | head -1)
[ -n "$so" ] || fail "image's library did not build"
elf_ok "$so" || fail "$so is not a $ARCH object"
grep -m1 '^cc: ' "$SRC/image/build/linux/release/objects/.flags" | sed 's/^/  stamp /'

heading "Hardening of the built library ($ARCH)"
hard=0
# Each listing is read whole before it is searched: under pipefail a grep -q that stops at its match leaves readelf
# writing into a closed pipe, and the SIGPIPE it dies of reads as no match.
seg=$(readelf -l -W "$so"); dyn=$(readelf -d -W "$so"); syms=$(readelf -s -W "$so"); dsyms=$(readelf --dyn-syms -W "$so")
grep -q GNU_RELRO <<<"$seg" && say "  PT_GNU_RELRO present" || { say "  no PT_GNU_RELRO"; hard=1; }
grep -E -q '\(BIND_NOW\)|\(FLAGS\).*BIND_NOW|\(FLAGS_1\).*NOW' <<<"$dyn" && say "  BIND_NOW set" || { say "  BIND_NOW not set"; hard=1; }
# A 32-bit x86 PIC object calls __stack_chk_fail_local, a hidden stub, rather than the dynamic symbol.
grep -E -q ' (UND|[0-9]+) __stack_chk_fail(_local)?(@| |$)' <<<"$syms" && say "  calls __stack_chk_fail" || { say "  no __stack_chk_fail reference"; hard=1; }
chk=$(awk '$7 == "UND" && $8 ~ /^__[a-z0-9_]+_chk(@|$)/ {sub(/@.*/, "", $8); print $8}' <<<"$dsyms" | sort -u | tr '\n' ' ')
[ -n "$chk" ] && say "  fortified calls: $chk" || { say "  no __*_chk reference"; hard=1; }

if [ "$STAGE" = 1 ]; then
  heading "Staging for image-host.sh ($ARCH)"
  [ $hard -eq 0 ] || fail "the library lacks hardening its flags ask for"
  H="$S/host"
  rm -rf "$H"; mkdir -p "$H/tools" "$S/locale"
  q=$(command -v "$QEMU") || fail "no $QEMU here"
  case "$(file -b "$q")" in *static*) ;; *) fail "$q is not statically linked, so it cannot run on another machine" ;; esac
  cp "$q" "$H/qemu" || fail "could not copy $q"
  rsync -a "$SYSROOT/" "$H/sysroot/" || fail "could not copy $SYSROOT"
  if [ "$LOC" != "$S/locale" ] && [ -e "$LOC/de_DE.UTF-8/LC_NUMERIC" ]; then
    rsync -a "$LOC/de_DE.UTF-8" "$S/locale/" || fail "could not copy the locale"
  fi
  cp "$S/probe" "$H/probe"
  for t in $sel; do
    [ -x "$LIBDIR/$t" ] || fail "$t did not build"
    elf_ok "$LIBDIR/$t" || fail "$LIBDIR/$t is not a $ARCH binary"
  done
  for t in resample_tool dump_ico_raster dump_webp_raster; do
    mk image "$APPS/$t" >> "$S/logs/build-image.log" 2>&1 || fail "$t did not build"
    elf_ok "$LIBDIR/$t" || fail "$LIBDIR/$t is not a $ARCH binary"
  done
  # The examples are among what test-run checks for (TEST_RUN_ARTIFACTS), so image-host.sh's test-run-check refuses a
  # tree without them.
  exs=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C "$SRC/image" -f Makefile -f - "${CROSS[@]}" PREFIX="$P" print-EXAMPLES 2>/dev/null)
  [ -n "$exs" ] || fail "make names no examples"
  for e in $exs; do
    mk image "$e" >> "$S/logs/build-image.log" 2>&1 || fail "$e did not build"
    elf_ok "$SRC/image/$e" || fail "$e is not a $ARCH binary"
  done
  ident=$(sed -n 's/^cc: [^=]* = [^ ]* //p' "$SRC/image/build/linux/release/objects/.flags")
  [ -n "$ident" ] || fail "the flag stamp records no compiler"
  {
    printf 'ARCH=%q\nTRIPLE=%q\nWORD=%q\nENDIAN=%q\nP=%q\nSRC=%q\nLIBDIR=%q\n' \
      "$ARCH" "$TRIPLE" "$WORD" "$ENDIAN" "$P" "$SRC" "$LIBDIR"
    printf 'LOC=%q\nSEL=%q\nCOMPILER=%q\n' "$S/locale" "$(echo $sel)" "$ident"
  } > "$H/env"
  ( cd "$S" && find host/qemu host/probe "${LIBDIR#$S/}" prefix/lib -type f -print0 | sort -z | xargs -0 sha256sum ) > "$H/manifest.sha256" \
    || fail "could not take the manifest"
  say "  qemu $(basename "$q") ($(stat -c %s "$H/qemu") bytes, static), sysroot $SYSROOT, $(wc -l < "$H/manifest.sha256") files in the manifest"
  say "  compiler: $ident"
  say "image.sh $ARCH: staged in $H; run image-host.sh $S where the container engine is"
  exit 0
fi

heading "Running image's tests ($ARCH)"
fails=(); total=0; ran=0; skips=()
[ $hard -eq 0 ] || fails+=("the library lacks hardening its flags ask for")
cd "$SRC/image" || fail "no $SRC/image"
mkdir -p tests/out/png tests/out/jpeg tests/out/bmp tests/out/gif tests/out/ico tests/out/webp tests/out/tiff
export GIMG_IMAGE_ROOT="$SRC/image" GIMG_ORACLE_REQUIRED=0
for t in $sel; do
  bin="$LIBDIR/$t"
  [ -x "$bin" ] || { fails+=("$t: not built"); printf '  %-34s NOT BUILT\n' "$t"; continue; }
  elf_ok "$bin" || fail "$bin is not a $ARCH binary: refusing to run it as one"
  start=$(date +%s)
  run_q "$bin" > "$S/logs/$t.log" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  passed=$(sed -n 's/^\[  PASSED  \] \([0-9]*\) test.*/\1/p' "$S/logs/$t.log" | tail -1); passed=${passed:-0}
  if [ $rc -ne 0 ]; then
    grep -a -E -B1 -A6 'Failure|FAILED|Abort|Segmentation|error:' "$S/logs/$t.log" | head -40 >&2
    fails+=("$t: exit $rc after ${secs}s")
    printf '  %-34s FAILED (exit %s, %ss)\n' "$t" "$rc" "$secs"
    continue
  fi
  if [ "$passed" -eq 0 ]; then fails+=("$t: exit 0 having passed no tests"); printf '  %-34s PASSED NOTHING\n' "$t"; continue; fi
  total=$((total + passed)); ran=$((ran + 1))
  while IFS= read -r line; do skips+=("$t: ${line#\[  SKIPPED \] }"); done < <(grep -a -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$' "$S/logs/$t.log")
  printf '  %-34s %5s passed  %5ss\n' "$t" "$passed" "$secs"
done
say ""
say "$ran of $nsel programs passed, $total tests on $ARCH ($ENDIAN-endian, ${WORD}-bit); ${#skips[@]} skipped:"
for s in "${skips[@]+"${skips[@]}"}"; do say "  - $s"; done
say "Not run here: the Python verifiers of make test (outside decoders reading the written files back)."

if [ ${#fails[@]} -gt 0 ]; then
  say ""; say "FAILURES (${#fails[@]}):"
  for f in "${fails[@]}"; do say "  $f"; done
  exit 1
fi
say "image.sh $ARCH: ok"

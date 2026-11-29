#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Runs INSIDE ghoti-cross-mingw64:deb13 or the wine image (through m1-win.sh), with the scratch tree at /w and image's
# dependencies installed in $WPREFIX by `m1-lib.sh deps`.  Builds image's library and every test program for win64
# with image's own Makefile (IMAGE_XWIN_TESTS selects by name, default all) and runs each under wine from the
# library's directory.  The comparisons against the pinned reference decoders need a container engine, which is not
# here, so GIMG_ORACLE_REQUIRED=0 turns each reference's sentinel into a skip, and the Python verifiers of make test
# are not run; every skip is listed by name, never asserted away.  One SUMMARY line; exit 0 only if everything built
# without a warning and every program passed at least one test.
set -u
P=$WPREFIX
FILTER=${IMAGE_XWIN_TESTS:-^test}
TMO=${IMAGE_XWIN_TIMEOUT:-5400}
mkdir -p /w/logs
cd /w/image || exit 2
names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -f Makefile -f - PREFIX=$P print-TEST_NAMES 2>/dev/null)
sel=$(tr ' ' '\n' <<<"$names" | grep -E "$FILTER" | sort)
[ -n "$sel" ] || { echo "no test program matches $FILTER"; exit 2; }
APPS=build/win64/release/apps
targets="all"
for n in $sel; do targets="$targets $APPS/$n.exe"; done
make -k -j8 PREFIX=$P $targets > /w/logs/image.tests.build.log 2>&1
rc_build=$?
echo "built $(wc -w <<<"$sel") programs requested (make exit $rc_build)"
[ $rc_build -eq 0 ] || grep -a -E -B2 -A8 ' error|Error [0-9]' /w/logs/image.tests.build.log | head -60
grep -m1 '^cc: ' build/win64/release/objects/.flags | sed 's/^/stamp /'
# The DLLs a test program imports, each of which must be on the wine-side PATH: a missing one ends every program
# before main with STATUS_DLL_NOT_FOUND, which an 8-bit exit status shows as 53.
probe=$(for n in $sel; do [ -e "$APPS/$n.exe" ] && { echo "$APPS/$n.exe"; break; }; done)
if [ -n "$probe" ]; then
  for d in $(objdump -p "$probe" | sed -n 's/^\s*DLL Name: //p'); do
    if [ -e "$P/bin/$d" ]; then echo "imports $d (prefix)"; else echo "imports $d (system)"; fi
  done
fi
mkdir -p tests/out/png tests/out/jpeg tests/out/bmp tests/out/gif tests/out/ico tests/out/webp tests/out/tiff
export GIMG_IMAGE_ROOT=/w/image GIMG_ORACLE_REQUIRED=0
tot=0; pass=0; skip=0; bad=0; progs=0
: > /w/logs/image.skipped.actual
for n in $sel; do
  t=$APPS/$n.exe
  [ -e "$t" ] || { bad=$((bad + 1)); echo "NOT BUILT: $n"; continue; }
  progs=$((progs + 1))
  start=$(date +%s)
  timeout "$TMO" "$t" > /w/logs/image.$n.out 2>&1; rc=$?
  out=$(tr -d '\r' < /w/logs/image.$n.out)
  secs=$(( $(date +%s) - start ))
  c=$(echo "$out" | sed -n 's/^\[==========\] \([0-9]*\) tests\? from.*/\1/p' | tail -1)
  p=$(echo "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) tests\?\..*/\1/p' | tail -1)
  s=$(echo "$out" | sed -n 's/^\[  SKIPPED \] \([0-9]*\) tests\?[.,].*/\1/p' | tail -1)
  tot=$((tot + ${c:-0})); pass=$((pass + ${p:-0})); skip=$((skip + ${s:-0}))
  echo "$out" | grep -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$' | sed 's/^\[  SKIPPED \] //' | sed "s|^|$n |" >> /w/logs/image.skipped.actual
  if [ $rc -ne 0 ] || [ -z "$c" ] || [ "${p:-0}" -eq 0 ]; then
    bad=$((bad + 1)); echo "TEST PROGRAM FAILED: $n rc=$rc (${secs}s)"; echo "$out" | grep -a -E -B1 -A6 'Failure|FAILED|error' | head -40
  else
    printf '  %-34s %5s passed  %4ss\n' "$n" "$p" "$secs"
  fi
done
echo "skipped, by name:"; sed 's/^/  - /' /w/logs/image.skipped.actual
echo "not run here: the Python verifiers of make test (outside decoders reading the written files back)"
warn=$(grep -c 'warning:' /w/logs/image.tests.build.log)
status=OK
{ [ $rc_build -ne 0 ] || [ $bad -ne 0 ] || [ $progs -eq 0 ] || [ $warn -ne 0 ]; } && status=FAIL
echo "SUMMARY image status=$status warnings=$warn programs=$progs tests=$tot passed=$pass skipped=$skip bad_programs=$bad"
[ $status = OK ]

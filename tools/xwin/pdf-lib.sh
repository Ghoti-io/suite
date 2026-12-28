#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Runs INSIDE ghoti-cross-mingw64:deb13 or the wine image (through m1-win.sh, which sources
# m1-env.sh first), with the scratch tree at /w and pdf and its dependencies installed in $WPREFIX
# by `m1-lib.sh deps` (pdf-run.sh's M1_DEPS).  Builds pdf's test programs and the fuzz-corpus
# replay for win64 with pdf's own Makefile and runs each under wine, from the library directory.
# One SUMMARY line; exit 0 only if every program passed and ran at least one test.
set -u
P=$WPREFIX
LIB="${PDF_LIB:-pdf}"
mkdir -p /w/logs
cd "/w/$LIB" || exit 2
names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -f Makefile -f - PREFIX=$P print-TEST_NAMES 2>/dev/null)
[ -n "$names" ] || { echo "no test programs named"; exit 2; }
APPS=build/win64/release/apps
targets="$APPS/fuzz/replay_core.exe"
for n in $names; do targets="$targets $APPS/$n.exe"; done
make -k -j4 PREFIX=$P $targets > /w/logs/pdf.tests.build.log 2>&1
rc_build=$?
echo "built $(wc -w <<<"$names") test programs and the replay (make exit $rc_build)"
# The programs load the library from the build directory, so it must be on wine's path too.
export WINEPATH="Z:\\w\\$LIB\\build\\win64\\release\\apps;$WINEPATH"
pass=0; skip=0; bad=0; progs=0
for n in $names; do
  t=$APPS/$n.exe
  [ -e "$t" ] || { bad=$((bad + 1)); echo "NOT BUILT: $n"; continue; }
  progs=$((progs + 1))
  timeout 3000 "$t" > /w/logs/pdf.$n.out 2>&1; rc=$?
  out=$(tr -d '\r' < /w/logs/pdf.$n.out)
  p=$(echo "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) tests\?\..*/\1/p' | tail -1)
  s=$(echo "$out" | sed -n 's/^\[  SKIPPED \] \([0-9]*\) tests\?[.,].*/\1/p' | tail -1)
  pass=$((pass + ${p:-0})); skip=$((skip + ${s:-0}))
  if [ $rc -ne 0 ] || [ "${p:-0}" -eq 0 ]; then
    bad=$((bad + 1)); echo "TEST PROGRAM FAILED: $n rc=$rc"
    echo "$out" | grep -a -B8 -A2 'Failure\|FAILED' | head -40
  else
    printf '  %-30s %5s passed\n' "$n" "$p"
    echo "$out" | grep -a '^\[  SKIPPED \] [A-Za-z]' | sed 's/^/    /'
  fi
done
timeout 3000 $APPS/fuzz/replay_core.exe $(find tests/fuzz/corpus/core -type f | sort) > /w/logs/pdf.replay.out 2>&1; rc=$?
tr -d '\r' < /w/logs/pdf.replay.out | tail -1
[ $rc -eq 0 ] || { bad=$((bad + 1)); echo "REPLAY FAILED rc=$rc"; }
warn=$(grep -c 'warning:' /w/logs/pdf.tests.build.log)
status=OK
{ [ $rc_build -ne 0 ] || [ $bad -ne 0 ] || [ $progs -eq 0 ] || [ $warn -ne 0 ]; } && status=FAIL
echo "SUMMARY $LIB status=$status warnings=$warn programs=$progs passed=$pass skipped=$skip bad_programs=$bad"
[ $status = OK ]

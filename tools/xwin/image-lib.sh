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
#
# With IMAGE_XWIN_ORACLE_ANSWERS=DIR the comparisons do run: each program asks its references through image's
# tests/oracle_gate.h, which answers from DIR - the answers a native run of the same tree recorded with
# GIMG_ORACLE_RECORD - and fails any question DIR holds no answer to, so the Windows build is compared with what the
# reference said about the same bytes.  The recording names the digest of the tree it was made over, and a replay
# over any other tree is refused, by the programs themselves.  Oracles are then required: an oracle test that skips
# fails the run.  Two controls run first over the programs that compare with a reference: without the recording and
# with GIMG_ORACLE_REQUIRED=0 every comparison must skip (which names them), and with oracles required every
# sentinel must fail.  With IMAGE_XWIN_TOOL_ANSWERS=DIR too, the questions a native verifier run asked of the
# library's own tools (image's tools/tool-answers.py) are put to the Windows tools here, and their answers kept in
# /w/tool-answers for image-host.sh, which runs the verifiers where the references are.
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
# The three tools the verifiers run are built too: image-host.sh runs make test-verify over this tree, and
# test-run-check refuses a build without them.
targets="all $APPS/resample_tool.exe $APPS/dump_ico_raster.exe $APPS/dump_webp_raster.exe"
for n in $sel; do targets="$targets $APPS/$n.exe"; done
# The examples are among what test-run checks for (TEST_RUN_ARTIFACTS), so image-host.sh's test-run-check refuses a
# tree without them.
exs=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -f Makefile -f - PREFIX=$P print-EXAMPLES 2>/dev/null)
[ -n "$exs" ] || { echo "make names no examples"; exit 2; }
targets="$targets $exs"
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
export GIMG_IMAGE_ROOT=/w/image
ANS=${IMAGE_XWIN_ORACLE_ANSWERS:-}
oracle_bad=0
skipped_of() { tr -d '\r' < "$1" | grep -a -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$' | sed 's/^\[  SKIPPED \] //' | sort -u; }
if [ -n "$ANS" ]; then
  [ -f "$ANS/TREE" ] || { echo "no recording in $ANS"; exit 2; }
  # The programs whose source defines a sentinel: the ones that compare with a reference.
  pairs=$(echo 'print-%: ; @: $(info $($*))' | make -s --no-print-directory -f Makefile -f - PREFIX=$P print-TEST_PAIRS 2>/dev/null)
  oracle_progs=""
  for pair in $pairs; do
    grep -q 'ORACLE_SENTINEL(' "${pair%%|*}" 2>/dev/null && oracle_progs="$oracle_progs ${pair##*|}"
  done
  echo "programs that compare with a reference:$oracle_progs"
  : > /w/logs/oracle-tests.txt
  for n in $oracle_progs; do
    t=$APPS/$n.exe
    [ -e "$t" ] || { echo "CONTROL: $n compares with a reference and was not built"; oracle_bad=1; continue; }
    GIMG_ORACLE_REQUIRED=0 timeout "$TMO" "$t" > /w/logs/census-$n.out 2>&1 || { echo "CONTROL: $n failed with no reference and GIMG_ORACLE_REQUIRED=0"; oracle_bad=1; }
    skipped_of /w/logs/census-$n.out | sed "s|^|$n |" >> /w/logs/oracle-tests.txt
    timeout "$TMO" "$t" --gtest_filter='*OracleIsReachable' > /w/logs/required-$n.out 2>&1; rc=$?
    ran=$(tr -d '\r' < /w/logs/required-$n.out | grep -c '^\[ RUN      \]')
    failed=$(tr -d '\r' < /w/logs/required-$n.out | grep -E '^\[  FAILED  \] [A-Za-z0-9_/]+\.[A-Za-z0-9_]+OracleIsReachable' | sed 's/ (.*//' | sort -u | wc -l)
    if [ $rc -ne 0 ] && [ "$ran" -gt 0 ] && [ "$failed" -eq "$ran" ]; then
      echo "control $n: $(grep -c "^$n " /w/logs/oracle-tests.txt) comparisons skip with GIMG_ORACLE_REQUIRED=0; with oracles required all $ran sentinels fail"
    else
      echo "CONTROL: $n: with oracles required and none reachable, $failed of $ran sentinels failed (exit $rc)"; oracle_bad=1
    fi
  done
  [ -s /w/logs/oracle-tests.txt ] || { echo "CONTROL: no test skipped without the references: the census saw no oracle test"; oracle_bad=1; }
  export GIMG_ORACLE_REPLAY=$ANS GIMG_ORACLE_MISSES=/w/logs/oracle-misses
  unset GIMG_ORACLE_REQUIRED
  echo "oracle answers replayed from $ANS (recorded over tree $(cat "$ANS/TREE")), oracles required"
else
  export GIMG_ORACLE_REQUIRED=0
fi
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
if [ -n "$ANS" ]; then
  o_pass=0; o_fail=0; o_skip=0
  while read -r prog name; do
    out=/w/logs/image.$prog.out
    if tr -d '\r' < "$out" | grep -a -q -E "^\[  SKIPPED \] $name\$"; then o_skip=$((o_skip + 1)); echo "oracle test SKIPPED: $prog $name"
    elif tr -d '\r' < "$out" | grep -a -q -E "^\[  FAILED  \] $name( |\$)"; then o_fail=$((o_fail + 1)); echo "oracle test FAILED: $prog $name"
    elif tr -d '\r' < "$out" | grep -a -q -E "^\[       OK \] $name( |\$)"; then o_pass=$((o_pass + 1))
    else o_fail=$((o_fail + 1)); echo "oracle test NOT RUN: $prog $name"
    fi
  done < /w/logs/oracle-tests.txt
  echo "oracle tests: $(wc -l < /w/logs/oracle-tests.txt), $o_pass passed, $o_fail failed, $o_skip skipped (answers replayed)"
  [ -d /w/logs/oracle-misses ] && echo "questions the recording holds no answer to: $(ls /w/logs/oracle-misses | wc -l) (in /w/logs/oracle-misses)"
  [ $((o_fail + o_skip)) -eq 0 ] || oracle_bad=1
fi
if [ -n "${IMAGE_XWIN_TOOL_ANSWERS:-}" ]; then
  rm -rf /w/tool-answers && cp -r "$IMAGE_XWIN_TOOL_ANSWERS" /w/tool-answers && rm -rf /w/tool-answers/answers
  python3 tools/tool-answers.py answer /w/tool-answers $APPS --suffix .exe || oracle_bad=1
  echo "the verifiers run where the references are: image-host.sh"
else
  echo "not run here: the Python verifiers of make test (outside decoders reading the written files back)"
fi
warn=$(grep -c 'warning:' /w/logs/image.tests.build.log)
status=OK
{ [ $rc_build -ne 0 ] || [ $bad -ne 0 ] || [ $progs -eq 0 ] || [ $warn -ne 0 ] || [ $oracle_bad -ne 0 ]; } && status=FAIL
echo "SUMMARY image status=$status warnings=$warn programs=$progs tests=$tot passed=$pass skipped=$skip bad_programs=$bad"
[ $status = OK ]

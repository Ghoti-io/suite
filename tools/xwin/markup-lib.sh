#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Runs INSIDE ghoti-cross-mingw64:deb13 or the wine image (through m1-win.sh, which sources m1-env.sh first),
# with the scratch tree at /w and markup's dependencies (text among them, for the tests) and markup itself installed in
# $WPREFIX by `m1-lib.sh deps` (markup-run.sh's M1_DEPS).  Builds markup's test programs for win64 with markup's own
# Makefile and runs each under wine, from the library directory (the tests read
# tests/ and third_party/ by relative path).  One SUMMARY line; exit 0 only if every program passed and ran at
# least one test.  A program that wine could not start (a connection reset before any test ran) is run again, at most
# twice, and listed.  The skips are listed by name (this script asserts none: a Windows skip is a finding to be read).
set -u
P=$WPREFIX
FILTER=${MARKUP_XWIN_TESTS:-^test}
mkdir -p /w/logs
cd /w/markup || exit 2
names=$(echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -f Makefile -f - PREFIX=$P print-TEST_NAMES 2>/dev/null)
sel=$(tr ' ' '\n' <<<"$names" | grep -E "$FILTER" | sort)
[ -n "$sel" ] || { echo "no test program matches $FILTER"; exit 2; }
APPS=build/win64/release/apps
targets=""
for n in $sel; do targets="$targets $APPS/$n.exe"; done
make -k -j4 PREFIX=$P $targets > /w/logs/markup.tests.build.log 2>&1
rc_build=$?
echo "built $(wc -w <<<"$sel") programs requested (make exit $rc_build)"
tot=0; pass=0; skip=0; bad=0; progs=0; retried=""
: > /w/logs/markup.skipped.actual
for n in $sel; do
  t=$APPS/$n.exe
  [ -e "$t" ] || { bad=$((bad + 1)); echo "NOT BUILT: $n"; continue; }
  progs=$((progs + 1))
  start=$(date +%s)
  attempt=0
  while :; do
    timeout 3000 "$t" > /w/logs/markup.$n.out 2>&1; rc=$?
    out=$(tr -d '\r' < /w/logs/markup.$n.out)
    # wine itself sometimes fails to start a program ("wine client error ... Connection reset by peer"): a
    # fault of the host's wine server, not of the program.  It is retried, only when that line is the whole of
    # the output (no test ran, no gtest line at all), at most twice, and every retry is listed in the summary.
    if [ $rc -ne 0 ] && ! grep -q '^\[' <<<"$out" && grep -q 'wine client error.*Connection reset by peer' <<<"$out" \
       && [ -z "$(grep -v -i -e fontconfig -e 'wine client error' -e '^[[:space:]]*$' <<<"$out")" ] && [ $attempt -lt 2 ]; then
      attempt=$((attempt + 1)); retried="$retried $n"; echo "RETRY $attempt: $n (wine connection reset before any test ran)"
      continue
    fi
    break
  done
  secs=$(( $(date +%s) - start ))
  c=$(echo "$out" | sed -n 's/^\[==========\] \([0-9]*\) tests\? from.*/\1/p' | tail -1)
  p=$(echo "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) tests\?\..*/\1/p' | tail -1)
  s=$(echo "$out" | sed -n 's/^\[  SKIPPED \] \([0-9]*\) tests\?[.,].*/\1/p' | tail -1)
  tot=$((tot + ${c:-0})); pass=$((pass + ${p:-0})); skip=$((skip + ${s:-0}))
  echo "$out" | grep -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$' | sed 's/^\[  SKIPPED \] //' | sed "s|^|$n |" >> /w/logs/markup.skipped.actual
  if [ $rc -ne 0 ] || [ -z "$c" ] || [ "${p:-0}" -eq 0 ]; then
    bad=$((bad + 1)); echo "TEST PROGRAM FAILED: $n rc=$rc"; echo "$out" | grep -vi fontconfig | tail -n 15
  else
    printf '  %-30s %5s passed  %4ss\n' "$n" "$p" "$secs"
  fi
done
echo "skipped, by name:"; sed 's/^/  - /' /w/logs/markup.skipped.actual
warn=$(grep -c 'warning:' /w/logs/markup.tests.build.log)
status=OK
{ [ $rc_build -ne 0 ] || [ $bad -ne 0 ] || [ $progs -eq 0 ] || [ $warn -ne 0 ]; } && status=FAIL
echo "SUMMARY markup status=$status warnings=$warn programs=$progs tests=$tot passed=$pass skipped=$skip bad_programs=$bad retried=$(wc -w <<<"$retried")"
[ -z "$retried" ] || echo "retried after a wine connection reset:$retried"
[ $status = OK ]

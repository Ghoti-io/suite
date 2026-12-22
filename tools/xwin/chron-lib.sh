#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Runs INSIDE the mingw container (through m1-win.sh) for chron-run.sh.
#
# Wine's GetDynamicTimeZoneInformation does not read the registry: it takes the Unix side's zone and finds the
# Windows zone with the same rules.  So each case sets the Unix zone, and the region with wine's reg.exe
# (Control Panel\International\Geo), and names the answer the library must give.  The last case is a control: it
# expects the wrong answer, and the test must fail.
#
# What wine cannot be made to say, and so only the plain-function tests in testWindows_local cover: daylight time
# turned off, a zone name CLDR does not have, and no name at all.
set -u
cd /w/chron || exit 2
A=build/win64/release/apps
TESTS="testWindows_local testLocal testEmbedded testZone testZonedb_release testTzif"
make -j4 all $(for t in $TESTS; do echo $A/$t.exe; done) TZDATA_DIR=/hostusr/share/zoneinfo PREFIX=$WPREFIX > /w/logs/chron.build.log 2>&1 || {
  tail -n 30 /w/logs/chron.build.log; echo "chron: did not build"; exit 2; }
echo "chron: built, $(grep -c 'warning:' /w/logs/chron.build.log) warnings"
bad=0
[ "$(grep -c 'warning:' /w/logs/chron.build.log)" = 0 ] || bad=1
export WINEPATH="$WINEPATH;Z:\\w\\chron\\build\\win64\\release\\apps"
unset TZ
for t in $TESTS; do
  timeout 600 $A/$t.exe > /w/logs/chron.$t.out 2>&1; rc=$?
  tr -d '\r' < /w/logs/chron.$t.out | grep -E '^\[  (PASSED|FAILED|SKIPPED)' | sed "s/^/$t: /"
  [ $rc -eq 0 ] || { bad=1; echo "$t: rc $rc"; tail -n 20 /w/logs/chron.$t.out; }
done

GEO='HKCU\Control Panel\International\Geo'
runs=0
# machine <Unix zone> <region> <expected>
machine() {
  wine reg add "$GEO" /v Name /t REG_SZ /d "$2" /f > /w/logs/chron.reg 2>&1 || {
    echo "chron: could not set the region"; tail -n 3 /w/logs/chron.reg; bad=1; machine_rc=2; return; }
  runs=$((runs + 1))
  # The test removes TZ from its own environment before it asks, so what answers is Windows' call.
  TZDIR=/hostusr/share/zoneinfo TZ="$1" GCHRON_TEST_WINDOWS_ZONE="$3" timeout 120 $A/testWindows_local.exe \
    --gtest_filter='WindowsMachine.*' > /w/logs/chron.machine.out 2>&1
  machine_rc=$?
  echo "  $1, region $2: $(tr -d '\r' < /w/logs/chron.machine.out | grep '^this machine')"
}
want() { machine "$@"; [ "$machine_rc" -eq 0 ] || { bad=1; echo "    WRONG, wanted $3"; }; }
echo "== the machine's own zone (offsets at 2026-09-20)"
want America/Los_Angeles US 'America/Los_Angeles -25200'
want America/Los_Angeles CA 'America/Vancouver -25200'
want America/New_York US 'America/New_York -14400'
want America/New_York CA 'America/Toronto -14400'
want America/New_York JP 'America/New_York -14400'
want America/St_Johns CA 'America/St_Johns -9000'
want Asia/Kolkata IN 'Asia/Calcutta 19800'
want Asia/Kathmandu NP 'Asia/Katmandu 20700'
echo "== control: this one must fail"
machine America/Los_Angeles US 'America/New_York -14400'
[ "$machine_rc" -eq 1 ] || { bad=1; echo "    the control did not fail"; }
[ $runs -eq 9 ] || { bad=1; echo "chron: $runs of 9 cases ran"; }
[ $bad -eq 0 ] && echo "chron: OK" || echo "chron: NOT OK"
exit $bad

#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# chron's system time zone on Windows, for win64 under wine (the m1 machinery: m1-env.sh, m1-win.sh).
#
#   suite/tools/xwin/chron-run.sh [scratch-dir]            (default /tmp/xwin-chron; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/chron-run.sh /w          inside Containerfile.wine's image
#
# Builds gtest, cutil and chron for win64, runs chron's zone tests, and then runs the one test that asks Windows
# with wine's zone and region changed before each run (chron-lib.sh).  This imitates MSYS2, it is not Windows
# (README.md).  Exit 0 only if chron-lib.sh says OK.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-chron}
if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "chron-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
fi
mkdir -p "$W/logs"
for l in cutil chron; do
  rsync -a --exclude build --exclude .git "$SRC/libs/$l/" "$W/$l/" || exit 2
done
in_container() { "$HERE/m1-win.sh" "$W" "$@"; }
echo "== dependencies"
in_container 'M1_DEPS="cutil:cutil" bash /tools/xwin/m1-lib.sh deps' > "$W/logs/deps.log" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "chron-run: the dependencies did not build" >&2; exit 2; }
echo "== chron"
in_container 'bash /tools/xwin/chron-lib.sh' > "$W/logs/chron.summary" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/chron.summary"
[ $rc -eq 0 ] && echo "chron-run: GREEN" || echo "chron-run: NOT GREEN"
exit $rc

#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# pdf's tests and fuzz-corpus replay for win64 under wine (the m1 machinery: m1-env.sh, m1-win.sh).
#
#   suite/tools/xwin/pdf-run.sh [scratch-dir]          (default /tmp/xwin-pdf; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/pdf-run.sh /w        inside Containerfile.wine's image
#
# Builds gtest, pdf's dependencies and pdf for win64 into a prefix in the scratch tree (`m1-lib.sh
# deps` with M1_DEPS set), then pdf-lib.sh builds and runs the test programs.  This imitates MSYS2,
# it is not Windows (README.md).  Exit 0 only if pdf-lib.sh says OK.  PDF_LIB=pdf-scene tests
# that library instead, building pdf and what else it needs first.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-pdf}
if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "pdf-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
fi
LIB="${PDF_LIB:-pdf}"
STACK="cutil security unicode certificate chron compress math regex url text markup pdf"
case "$LIB" in
  pdf) ;;
  pdf-scene) STACK="$STACK color image shape-geometry shape-scene shape-cpu font pdf-scene" ;;
  *) echo "pdf-run: PDF_LIB must be pdf or pdf-scene" >&2; exit 2 ;;
esac
mkdir -p "$W/logs"
for l in $STACK; do
  rsync -a --exclude build --exclude .git --exclude third_party "$SRC/libs/$l/" "$W/$l/" || exit 2
done
in_container() { "$HERE/m1-win.sh" "$W" "$@"; }
deps=""
for l in $STACK; do deps="$deps $l:$l"; done
echo "== dependencies"
in_container "M1_DEPS='$deps' bash /tools/xwin/m1-lib.sh deps" > "$W/logs/deps.log" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "pdf-run: the dependencies did not build" >&2; exit 2; }
echo "== pdf"
in_container "PDF_LIB=$LIB bash /tools/xwin/pdf-lib.sh" > "$W/logs/pdf.summary" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/pdf.summary"
[ $rc -eq 0 ] && echo "pdf-run: GREEN" || echo "pdf-run: NOT GREEN"
exit $rc

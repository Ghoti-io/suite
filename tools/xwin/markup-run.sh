#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# markup's tests (CSS and CSSOM, HTML, XML, the document tree, animation, the Encoding Standard) for win64 under
# wine (the m1 machinery: m1-env.sh, m1-win.sh).
#
#   suite/tools/xwin/markup-run.sh [scratch-dir]          (default /tmp/xwin-markup; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/markup-run.sh /w        inside Containerfile.wine's image
#
# Builds gtest, cutil, unicode, chron, regex, url, security, math, text and markup for win64 into a prefix in the scratch
# tree (`m1-lib.sh deps` with M1_DEPS set; text because markup's tests need it), then markup-lib.sh builds and runs
# the test programs.  This imitates MSYS2, it is not Windows (README.md).  Exit 0 only if markup-lib.sh says OK.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-markup}
if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "markup-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
fi
mkdir -p "$W/logs"
for l in cutil unicode chron regex url security math text markup; do
  rsync -a --exclude build --exclude .git "$SRC/libs/$l/" "$W/$l/" || exit 2
done
in_container() { "$HERE/m1-win.sh" "$W" "$@"; }
echo "== dependencies"
in_container 'M1_DEPS="cutil:cutil unicode:unicode chron:chron regex:regex url:url security:security math:math text:text markup:markup" bash /tools/xwin/m1-lib.sh deps' > "$W/logs/deps.log" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "markup-run: the dependencies did not build" >&2; exit 2; }
echo "== markup"
in_container 'bash /tools/xwin/markup-lib.sh' > "$W/logs/markup.summary" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/markup.summary"
[ $rc -eq 0 ] && echo "markup-run: GREEN" || echo "markup-run: NOT GREEN"
exit $rc

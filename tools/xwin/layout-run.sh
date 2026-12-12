#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# `make test` of layout-inline and of layout for win64 under wine (the m1 machinery: m1-env.sh, m1-win.sh).
#
#   suite/tools/xwin/layout-run.sh [scratch-dir]            (default /tmp/xwin-layout; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/layout-run.sh /w         inside Containerfile.wine's image
#
# Builds gtest and the libraries under layout-inline for win64 into a prefix in the scratch tree (`m1-lib.sh deps`
# with M1_DEPS set), then `m1-lib.sh lib` for layout-inline and for layout: each library's own all, install, test and
# examples, every test program again on its own, and the skips by name.  layout's `make test` includes its corpus,
# which the win64 build answers and which is scored against the recordings committed from the browsers.  The checkout
# must hold what the two libraries' fetch scripts put in third_party/.  This imitates MSYS2, it is not Windows
# (README.md).  Exit 0 only if both libraries are OK.  LAYOUT_INLINE_XWIN_CFLAGS adds C flags to layout-inline's
# build alone, for gating layout while layout-inline has an error of its own on this target; the run then says so
# and is not green, because layout-inline's summary counts the warnings.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-layout}
if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "layout-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
fi
mkdir -p "$W/logs"
UNDER="cutil security unicode chron compress math regex color text markup image shape-geometry shape-scene shape-cpu font"
for l in $UNDER layout-inline layout; do
  rsync -a --exclude build --exclude .git "$SRC/libs/$l/" "$W/$l/" || exit 2
done
in_container() { "$HERE/m1-win.sh" "$W" "$@"; }
DEPS=""
for l in $UNDER; do DEPS="$DEPS $l:$l"; done
echo "== dependencies"
in_container "M1_DEPS=\"${DEPS# }\" bash /tools/xwin/m1-lib.sh deps" > "$W/logs/deps.log" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "layout-run: the dependencies did not build" >&2; exit 2; }
status=0
for l in layout-inline layout; do
  echo "== $l"
  env=""
  if [ $l = layout-inline ] && [ -n "${LAYOUT_INLINE_XWIN_CFLAGS:-}" ]; then
    env="EXTRA_CFLAGS='$LAYOUT_INLINE_XWIN_CFLAGS'"
    echo "layout-run: layout-inline is built with $LAYOUT_INLINE_XWIN_CFLAGS"
  fi
  in_container "$env bash /tools/xwin/m1-lib.sh lib $l" > "$W/logs/$l.summary" 2>&1; rc=$?
  grep -vi fontconfig "$W/logs/$l.summary"
  [ $rc -eq 0 ] || status=1
  # layout cannot be built without layout-inline's installed library.
  [ -f "$W/prefix/bin/libghoti.io-$l-0.dll" ] || { echo "layout-run: $l was not installed" >&2; status=1; break; }
done
[ $status -eq 0 ] && echo "layout-run: GREEN" || echo "layout-run: NOT GREEN"
exit $status

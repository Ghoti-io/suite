#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# image's test programs for win64 under wine (the m1 machinery: m1-env.sh, m1-win.sh).
#
#   suite/tools/xwin/image-run.sh [scratch-dir]            (default /tmp/xwin-image; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/image-run.sh /w          inside Containerfile.wine's image
#
# Builds gtest and the libraries image depends on (cutil, security, compress, math, color) for win64 into a prefix in the
# scratch tree (`m1-lib.sh deps` with M1_DEPS set), then image-lib.sh builds and runs image's test programs.  image's
# checkout must hold its fetched and generated test inputs (`make test-inputs` run in it).  This imitates MSYS2, it is
# not Windows (README.md).  Exit 0 only if image-lib.sh says OK.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-image}
if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "image-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
fi
mkdir -p "$W/logs"
LIBS="cutil security compress math color image"
for l in $LIBS; do
  # /build, anchored: a bare "build" also drops image's tests/tools/*/build, the oracle tools test-inputs made.
  rsync -a --exclude /build --exclude .git "$SRC/libs/$l/" "$W/$l/" || exit 2
done
[ -d "$W/image/tests/data/tiff-corpus" ] || { echo "image-run: image's test inputs are missing: run make test-inputs in it first" >&2; exit 2; }
in_container() { "$HERE/m1-win.sh" "$W" "$@"; }
DEPS=""
for l in $LIBS; do [ $l = image ] || DEPS="$DEPS $l:$l"; done
echo "== dependencies"
in_container "M1_DEPS=\"${DEPS# }\" bash /tools/xwin/m1-lib.sh deps" > "$W/logs/deps.log" 2>&1; rc=$?
cat "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "image-run: the dependencies did not build" >&2; exit 2; }
echo "== image"
in_container 'bash /tools/xwin/image-lib.sh' > "$W/logs/image.summary" 2>&1; rc=$?
cat "$W/logs/image.summary"
[ $rc -eq 0 ] && echo "image-run: GREEN" || echo "image-run: NOT GREEN"
exit $rc

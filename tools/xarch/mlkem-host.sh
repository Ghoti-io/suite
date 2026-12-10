#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Host side of mlkem.sh: stages cutil and security as COMMITTED (git archive
# HEAD: either may be mid-edit, and what is being tested is security as it
# is) and runs the check in the ghoti-xarch image.
#
#   suite/tools/xarch/mlkem-host.sh [scratch-dir]   (default /tmp/mlkem-xarch)
#
# XARCH_IMAGE names the image (default ghoti-xarch:sid-gcc16, GCC 16.2.0 for
# every cross target; ghoti-xarch:deb13 has Debian 13's GCC 14).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
D=${1:-/tmp/mlkem-xarch}
rm -rf "$D/deps" && mkdir -p "$D/deps" || exit 2
for lib in cutil security; do
  mkdir -p "$D/deps/$lib" && git -C "$ROOT/libs/$lib" archive HEAD | tar -x -C "$D/deps/$lib" || exit 2
  echo "staged $lib $(git -C "$ROOT/libs/$lib" rev-parse --short HEAD)"
done
exec podman run --rm --init -v "$ROOT:/work:ro,z" -v "$D/deps:/deps:ro,z" \
  "localhost/${XARCH_IMAGE:-ghoti-xarch:sid-gcc16}" bash /work/suite/tools/xarch/mlkem.sh

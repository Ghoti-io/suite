#!/bin/bash
# Host side of tls.sh: stages cutil, security, unicode, certificate and tls as
# COMMITTED (git archive HEAD: one of them may be mid-edit,
# and what is being tested is tls against the others as they are) and runs the
# check in the ghoti-xarch image.
#
#   suite/tools/xarch/tls-host.sh [scratch-dir]       (default /tmp/tls-xarch)
#
# XARCH_IMAGE names the image (default ghoti-xarch:sid-gcc16, GCC 16.2.0 for
# every cross target; ghoti-xarch:deb13 has Debian 13's GCC 14).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
D=${1:-/tmp/tls-xarch}
rm -rf "$D/deps" && mkdir -p "$D/deps" || exit 2
for lib in cutil security unicode certificate tls; do
  mkdir -p "$D/deps/$lib" && git -C "$ROOT/libs/$lib" archive HEAD | tar -x -C "$D/deps/$lib" || exit 2
done
exec podman run --rm -v "$ROOT:/work:ro,z" -v "$D/deps:/deps:ro,z" \
  "localhost/${XARCH_IMAGE:-ghoti-xarch:sid-gcc16}" bash /work/suite/tools/xarch/tls.sh

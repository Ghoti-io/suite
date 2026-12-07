#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Host side of certificate.sh: stages cutil, security, unicode and certificate
# as COMMITTED (git archive HEAD: one of them may be mid-edit, and what is
# being tested is certificate against the others as they are) and runs the
# check in the ghoti-xarch image, with the PKITS certificates that
# libs/certificate/tools/pkits/fetch.sh unpacked.
#
#   suite/tools/xarch/certificate-host.sh [scratch-dir]   (default /tmp/certificate-xarch)
#
# XARCH_IMAGE names the image (default ghoti-xarch:sid-gcc16, GCC 16.2.0 for
# every cross target; ghoti-xarch:deb13 has Debian 13's GCC 14).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
D=${1:-/tmp/certificate-xarch}
P=$ROOT/libs/certificate/tools/pkits/data/certs
[ "$(ls "$P" 2>/dev/null | wc -l)" -ge 400 ] ||
  { echo "certificate-host.sh: no PKITS certificates in $P: run libs/certificate/tools/pkits/fetch.sh" >&2; exit 2; }
rm -rf "$D/deps" && mkdir -p "$D/deps" || exit 2
for lib in cutil security unicode certificate; do
  mkdir -p "$D/deps/$lib" && git -C "$ROOT/libs/$lib" archive HEAD | tar -x -C "$D/deps/$lib" || exit 2
  echo "staged $lib $(git -C "$ROOT/libs/$lib" rev-parse --short HEAD)"
done
exec podman run --rm -v "$ROOT:/work:ro,z" -v "$D/deps:/deps:ro,z" -v "$P:/pkits:ro,z" \
  "localhost/${XARCH_IMAGE:-ghoti-xarch:sid-gcc16}" bash /work/suite/tools/xarch/certificate.sh

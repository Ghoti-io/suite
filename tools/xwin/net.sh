#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Cross-compiles net, certificate-fetch, http-server and http-client, and the
# eight libraries under them, for win64 with their own Makefiles; builds all of
# the four libraries' examples and test programs; and runs them under wine, with controls that must fail.
#
#   suite/tools/xwin/net.sh [scratch-dir]            (default /tmp/xwin-net; podman on the host)
#   M1_IN_IMAGE=1 suite/tools/xwin/net.sh /w         inside Containerfile.wine's image
#
# The twelve libraries (cutil, security, unicode, chron, certificate, tls,
# compress, http, net, certificate-fetch, http-server, http-client) are taken as COMMITTED (git archive HEAD), not as the
# working trees stand. A tree without its .git, which is how a checkout may be
# handed to another machine, is taken as it is, and the output says so.
#
# Every test program is run even after one has failed, NET_XWIN_JOBS of them at
# once (4), and each has NET_XWIN_TIMEOUT seconds (600).
#
# What a green run means is at the top of net-win.sh, which is the part inside
# the image. It does not mean the same on a Windows machine: wine is not
# Windows (README.md). Exit status is 0 only if every step held and every
# planted defect was caught.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
W=${1:-/tmp/xwin-net}

if [ -n "${M1_IN_IMAGE:-}" ]; then
  [ "$W" = /w ] || { echo "net.sh: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
else
  command -v podman >/dev/null || { echo "net.sh: podman is needed on the host" >&2; exit 2; }
  [ -d /usr/lib/wine ] || { echo "net.sh: the host needs wine in /usr/lib/wine" >&2; exit 2; }
  [ -d /usr/src/googletest ] || { echo "net.sh: the host needs googletest sources in /usr/src/googletest" >&2; exit 2; }
fi

mkdir -p "$W/logs" || exit 2
for lib in cutil security unicode chron certificate tls compress http net certificate-fetch http-server http-client; do
  from=$ROOT/libs/$lib
  rm -rf "${W:?}/$lib" && mkdir -p "$W/$lib" || exit 2
  if [ -e "$from/.git" ]; then
    git -C "$from" archive HEAD | tar -x -C "$W/$lib" || exit 2
    echo "$lib: $(git -C "$from" rev-parse --short HEAD)"
  elif [ -f "$from/Makefile" ]; then
    (cd "$from" && tar cf - --exclude=./build --exclude=./docs .) | tar -x -C "$W/$lib" || exit 2
    echo "$lib: no .git, taken as it stands"
  else
    echo "net.sh: there is no $from" >&2; exit 2
  fi
done
"$HERE/m1-win.sh" "$W" "NET_XWIN_JOBS=${NET_XWIN_JOBS:-4} NET_XWIN_TIMEOUT=${NET_XWIN_TIMEOUT:-600} NET_XWIN_PARTS='${NET_XWIN_PARTS:-tests examples plants}' bash /tools/xwin/net-win.sh"

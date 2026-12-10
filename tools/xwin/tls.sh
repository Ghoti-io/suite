#!/bin/bash
# Cross-compiles cutil, security, unicode, certificate and tls for win64 with
# their own Makefiles and runs tls's unit tests under wine, with controls that must
# fail.
# Host side: needs podman, rsync, wine and googletest sources.
#
#   suite/tools/xwin/tls.sh [scratch-dir]      (default /tmp/xwin-tls)
#
# All five libraries are taken as COMMITTED (git archive HEAD), not as the
# working tree stands: one of them may be mid-edit, and what is being tested
# is tls against certificate, unicode, security and cutil as they are.
#
# What a green run means: the Windows arms of the five Makefiles build the
# libraries and tls's tests with the real Windows headers; the DLL carries the
# dllexport arm of GTLS_API; every unit test, the RFC 8448 known answers and
# the loopback of a real client against a real server among them, passes under
# wine, and so do RFC 8448's resumed trace and a real client and server resuming
# a ticket; and RFC 8448's 0-RTT trace and early data through a real client and
# server pass too; and so do client authentication's tests in both versions,
# post-handshake authentication and the thread-contract test (std::thread,
# which the image's mingw-w64 GCC 14 provides under its win32 thread model,
# as GCC has since 13), every test passing but fourteen that skip themselves on
# every platform; and a planted defect in the key
# schedule, another in the record nonce, a third in the PSK binder, a fourth in
# the early secret's label, a fifth in the TLS 1.2 key block's label and a
# sixth in the client's TLS 1.2 CertificateVerify (signed over one byte less
# than the handshake) are each caught by the same run. It
# does not mean the same on a Windows machine: wine
# is not Windows (see README.md).
# Exit status is 0 only if every step held and every planted defect was caught.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
W=${1:-/tmp/xwin-tls}

for need in podman; do
  command -v $need >/dev/null || { echo "tls.sh: $need is needed on the host" >&2; exit 2; }
done
[ -d /usr/lib/wine ] || { echo "tls.sh: the host needs wine in /usr/lib/wine" >&2; exit 2; }
[ -d /usr/src/googletest ] || { echo "tls.sh: the host needs googletest sources in /usr/src/googletest" >&2; exit 2; }

mkdir -p "$W/logs"
for lib in cutil security unicode certificate tls; do
  rm -rf "$W/$lib" && mkdir -p "$W/$lib" &&
    git -C "$ROOT/libs/$lib" archive HEAD | tar -x -C "$W/$lib" || exit 2
done
"$HERE/m1-win.sh" "$W" "bash /tools/xwin/tls-win.sh"

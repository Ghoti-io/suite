#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Compiles security's SHA-3 and ML-KEM-768 sources for win64 with -Werror,
# as committed (git archive HEAD of cutil and security), and compiles a copy
# of mlkem768.c with one planted warning, which must fail: a compile that
# has never been seen to fail may not be passing -Werror at all.
#
#   suite/tools/xwin/mlkem.sh [scratch-dir]        (default /tmp/mlkem-xwin)
#
# IMAGE names the image (default ghoti-cross-mingw64:deb13, Debian 13's
# MinGW-w64 GCC). This is a compile, not a run: run-security.sh is what runs
# security's probe under wine.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
IMAGE=${IMAGE:-localhost/ghoti-cross-mingw64:deb13}
D=${1:-/tmp/mlkem-xwin}
rm -rf "$D/deps" && mkdir -p "$D/deps" || exit 2
for lib in cutil security; do
  mkdir -p "$D/deps/$lib" && git -C "$ROOT/libs/$lib" archive HEAD | tar -x -C "$D/deps/$lib" || exit 2
  echo "staged $lib $(git -C "$ROOT/libs/$lib" rev-parse --short HEAD)"
done
exec podman run --rm --init -v "$D/deps:/deps:rw,z" "$IMAGE" bash -c '
set -u
CC=x86_64-w64-mingw32-gcc
G=/deps/gen
mkdir -p $G/ghoti.io/cutil $G/ghoti.io/security /deps/obj
for spec in "cutil GHOTIIO_CUTIL_LIBVER_GEN_H CUTIL" "security GHOTI_IO_GSEC_LIBVER_GEN_H SECURITY"; do
  set -- $spec
  printf "#ifndef %s\n#define %s\n#define GHOTIIO_%s_NAME ghotiio_%s_xwin\n#define GHOTIIO_%s_VERSION \"0.0.0-xwin\"\n#define GHOTIIO_%s_VERSION_MAJOR 0\n#define GHOTIIO_%s_VERSION_MINOR 0\n#define GHOTIIO_%s_VERSION_PATCH 0\n#endif\n" \
    $2 $2 $3 $1 $3 $3 $3 $3 > $G/ghoti.io/$1/libver_gen.h
done
# cutil'"'"'s float.h names the C type of each width; float_identifier.c decides it
# by running on the target, and the same choice (long double, then double,
# then float) is read here from the cross compiler'"'"'s own type sizes.
pick() {
  local bytes=$(( $1 / 8 )) t
  for t in "LONG_DOUBLE:long double" "DOUBLE:double" "FLOAT:float"; do
    if [ "$($CC -dM -E - < /dev/null | sed -n "s/^#define __SIZEOF_${t%%:*}__ //p")" = "$bytes" ]; then
      echo "${t#*:}"; return
    fi
  done
}
f32=$(pick 32); f64=$(pick 64)
[ -n "$f32" ] && [ -n "$f64" ] || { echo "FAIL: no float type of 32 or 64 bits"; exit 1; }
sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" /deps/cutil/src/float.h.template > $G/ghoti.io/cutil/float.h
echo "float.h: 32 bits is $f32, 64 bits is $f64"
FLAGS="-pedantic-errors -Wall -Wextra -Werror -Wfloat-conversion -fstrict-aliasing -Wstrict-aliasing=1 -std=c17 -O2 -DGSEC_BUILD -DGSEC_STATIC -DGHOTIIO_CUTIL_STATIC"
INC="-I /deps/cutil/include -I /deps/security/include -I /deps/security/src -I $G"
echo "compiler: $($CC -dumpfullversion)"
status=0
for f in src/sha3/sha3.c src/mlkem/mlkem768.c; do
  if $CC $FLAGS $INC -c /deps/security/$f -o /deps/obj/$(basename $f .c).o; then
    echo "compiled $f for win64 with -Werror"
  else
    echo "FAIL: $f"; status=1
  fi
done
# The control: an unused local in a copy of mlkem768.c must fail -Werror.
mkdir -p /deps/plant
cp -a /deps/security/src /deps/plant/
sed "0,/^int mlkem768_check_ek(/s//static void xwin_plant(void) { int unused_by_plant; }\nint mlkem768_check_ek(/" \
  /deps/security/src/mlkem/mlkem768.c > /deps/plant/src/mlkem/mlkem768.c
if cmp -s /deps/plant/src/mlkem/mlkem768.c /deps/security/src/mlkem/mlkem768.c; then
  echo "FAIL: the plant did not apply"; status=1
elif $CC $FLAGS $INC -I /deps/plant/src -c /deps/plant/src/mlkem/mlkem768.c -o /deps/obj/plant.o 2>/deps/plant.err; then
  echo "FAIL: NOT CAUGHT, the planted warning compiled"; status=1
elif grep -q "unused_by_plant" /deps/plant.err; then
  echo "caught: the planted copy fails: $(grep -m1 "error:" /deps/plant.err | sed "s/.*error: //")"
else
  echo "FAIL: the planted copy failed for another reason:"; head -5 /deps/plant.err; status=1
fi
[ $status -eq 0 ] && echo "PASS: both compile with -Werror for win64, and the plant fails" || echo "FAIL"
exit $status
'

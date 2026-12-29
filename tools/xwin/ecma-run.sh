#!/bin/bash
# Cross-builds lang-ecmascript for win64 and runs it under the host's wine.
#
# M1_COMPILER=clang (with M1_IN_IMAGE, in Containerfile.wine-clang's image) builds it all with clang. The gcc run
# wants that image too: check-result-mixing compiles with clang as well and fails where there is none.
#
#   suite/tools/xwin/ecma-run.sh [scratch-dir]       (default /tmp/xwin-ecma)
#   M1_IN_IMAGE=1 suite/tools/xwin/ecma-run.sh /w     inside Containerfile.wine's image
#
# The same machinery as m1-run.sh (m1-win.sh, m1-env.sh, m1-lib.sh: the library's own Makefile in
# ghoti-cross-mingw64:deb13, made to imitate MSYS2 well enough to take its Windows arm; it is not Windows),
# for the one library and what it needs: its dependencies (read from libraries.txt) are built and installed
# into a prefix in the scratch tree, then lang-ecmascript's `make all install test examples` run, with every
# test program, example and the benchmark smoke run by itself. The libraries' fetched corpora (test262, the
# real-world corpus) must be present under libs/lang-ecmascript/third_party (`make fetch-test262 fetch-corpus`),
# because `make test` reads them. The gates that run Python run the host's.
#
# Exit status 0 only if the library is OK: every make target, every program and every example passed, with no
# compiler warning, and the skips are exactly the ones m1-skips.txt names for it.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SRC=${M1_SRC:-$ROOT}
W=${1:-/tmp/xwin-ecma}
LIB=lang-ecmascript
# What the library needs, from the manifest in build order, as the source:dll pairs m1-lib.sh takes.
DEPS=$("$HERE/../stack-of.sh" "$HERE/../../libraries.txt" "$LIB" | grep -vx "$LIB" | sed 's/.*/&:&/' | tr '\n' ' ')
[ -n "$DEPS" ] || { echo "ecma-run: no dependencies for $LIB in libraries.txt" >&2; exit 2; }

if [ -n "${M1_IN_IMAGE:-}" ]; then
  # Inside the wine image (Containerfile.wine); the scratch tree must be /w and suite/tools /tools.
  [ "$W" = /w ] || { echo "ecma-run: with M1_IN_IMAGE the scratch directory is /w" >&2; exit 2; }
  command -v rsync >/dev/null || { echo "ecma-run: rsync is needed" >&2; exit 2; }
else
  for need in podman rsync bison flex m4 python3; do
    command -v $need >/dev/null || { echo "ecma-run: $need is needed on the host" >&2; exit 2; }
  done
  [ -d /usr/lib/wine ] || { echo "ecma-run: the host needs wine in /usr/lib/wine" >&2; exit 2; }
  [ -d /usr/src/googletest ] || { echo "ecma-run: the host needs googletest sources in /usr/src/googletest" >&2; exit 2; }
fi
[ -d "$SRC/libs/$LIB/third_party/test262" ] && [ -d "$SRC/libs/$LIB/third_party/corpus" ] ||
  { echo "ecma-run: $SRC/libs/$LIB/third_party has no test262 or corpus; fetch them in the library first" >&2; exit 2; }
mkdir -p "$W/logs"
for d in $DEPS $LIB:$LIB; do
  l=${d%%:*}
  rsync -a --exclude /build --exclude .git "$SRC/libs/$l/" "$W/$l/" || exit 2
done

in_container() { "$HERE/m1-win.sh" "$W" "$@"; }

echo "== dependencies"
in_container "M1_DEPS='$DEPS' bash /tools/xwin/m1-lib.sh deps" > "$W/logs/deps.log" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/deps.log"
[ $rc -eq 0 ] || { echo "ecma-run: the dependencies did not build" >&2; exit 2; }

echo "== $LIB"
# Every gate of the library's own TEST_GATES, so that a new one is run here without an edit, but:
# check-rule-codes and check-catalog, which compare a registry with the repository's history and so need git,
# which the container lacks; the torture, mark-torture and weak-poison arms and the sanitizer build, which are runs of the
# collector and of a sanitizer that this gate does not have; check-tsan-agents, ThreadSanitizer being Linux
# only; and check-planted-patches, which needs patch(1), lacking in the container, and reads only patch files and
# sources that are the same on every target (the host's own `make test` runs them all).
# GLECMA_TEST_SLOW is for the emulated runs (smaller sweeps).
NOT_HERE="check-rule-codes check-catalog test-torture test-mark-torture test-weak-poison check-sanitizer-build check-tsan-agents check-planted-patches"
ALL_GATES=$(sed -n 's/^TEST_GATES ?= //p' "$W/$LIB/Makefile")
[ -n "$ALL_GATES" ] || { echo "ecma-run: the library's Makefile has no TEST_GATES line" >&2; exit 2; }
GATES=
for g in $ALL_GATES; do
  case " $NOT_HERE " in *" $g "*) ;; *) GATES="$GATES $g" ;; esac
done
GATES=${GATES# }
in_container "GLECMA_TEST_SLOW=1 TEST_GATES='$GATES' bash /tools/xwin/m1-lib.sh lib $LIB" > "$W/logs/$LIB.summary" 2>&1; rc=$?
grep -vi fontconfig "$W/logs/$LIB.summary" | grep -v '^SUMMARY'
grep -h '^SUMMARY' "$W/logs/$LIB.summary"
[ $rc -eq 0 ] && echo "ecma-run: GREEN" || echo "ecma-run: NOT GREEN"
exit $rc

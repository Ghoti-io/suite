#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The verifiers of image's `make test` over a win64 run, on a machine that has the container engine the references
# need but no wine.
#
#   image-host.sh SCRATCH_DIR
#
# SCRATCH_DIR is the tree image-run.sh ran in (its /w): image/ holds the win64 build and the files its test programs
# wrote, prefix/ its dependencies, and tool-answers/ what the Windows builds of resample_tool, dump_ico_raster and
# dump_webp_raster answered to the questions a native verifier run asked them (image-lib.sh with
# IMAGE_XWIN_TOOL_ANSWERS).  This runs `make test-verify` there - the same verifiers, reading the files the Windows
# programs wrote - with those three tools answered from tool-answers/ (image's tools/tool-answers.py replay), so a
# question they were never asked fails its verifier.  It compiles nothing, refuses the build if test-run-check does,
# and fails if any build file changes.
set -u
W=$(cd "${1:?usage: image-host.sh SCRATCH_DIR}" && pwd) || exit 2
L=$W/logs/host
mkdir -p "$L"
fail() { printf '\nimage-host.sh: FAIL: %s\n' "$*" >&2; exit 1; }
cd "$W/image" || fail "no $W/image"
[ -d "$W/tool-answers/answers" ] || fail "no answered tool questions in $W/tool-answers"
STAMP=build/win64/release/objects/.flags
[ -f "$STAMP" ] || fail "no win64 build in $W/image"
# The compiler the build recorded, without its program name: "(GCC) 14-win32 [x86_64-w64-mingw32]".
ident=$(sed -n 's/^cc: [^=]* = [^ ]* //p' "$STAMP")
[ -n "$ident" ] || fail "the flag stamp records no compiler"
export PKG_CONFIG_PATH=$W/prefix/share/pkgconfig
MK=(make --no-print-directory UNAME_S=MINGW64_NT-10.0-26100 PREFIX="$W/prefix")
unset GIMG_ORACLE_REQUIRED

"${MK[@]}" test-run-check TEST_COMPILER='(GCC) 16.2.0' > "$L/check-wrong.log" 2>&1 \
  && fail "test-run-check accepted the win64 tree for a compiler that did not build it"
grep -q 'built by another compiler' "$L/check-wrong.log" || { cat "$L/check-wrong.log"; fail "test-run-check refused for another reason"; }
"${MK[@]}" test-run-check TEST_COMPILER="$ident" > "$L/check.log" 2>&1 || { cat "$L/check.log"; fail "test-run-check refused the build"; }
echo "test-run-check: refused for '(GCC) 16.2.0', accepted for '$ident': $(grep '^### test-run:' "$L/check.log")"

python3 tools/tool-answers.py wrappers "$W/tool-answers" "$W/tool-replay" replay --suffix .exe || fail "could not write the stand-ins"
touch "$L/.start"
"${MK[@]}" test-verify TEST_COMPILER="$ident" TEST_TOOL_DIR="$W/tool-replay" > "$L/verify.log" 2>&1
rc=$?
sed 's/\x1b\[[0-9;]*m//g' "$L/verify.log" | grep -a -E 'verification passed\.' | sed 's/^/  /'
n=$(grep -a -c 'verification passed\.' "$L/verify.log")
newer=$(find build -newer "$L/.start" -type f \( -name '*.o' -o -name '*.a' -o -name '*.dll*' -o -path '*/apps/*' \) | head -5)
[ -z "$newer" ] || { echo "build files changed during the run: $newer"; rc=1; }
if [ $rc -ne 0 ]; then
  grep -a -B3 -A25 -E 'FAILED|Error [0-9]|Traceback|tool-answers:|\*\*\*' "$L/verify.log" | head -80
fi
echo "SUMMARY image-host win64 verifiers_passed=$n make_exit=$rc"
[ $rc -eq 0 ]

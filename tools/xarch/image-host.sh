#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The second half of image's cross-target gate: every test program and every verifier of image, built for a foreign
# target by `IMAGE_XARCH_STAGE=1 image.sh ARCH`, run on a machine that has the container engine the pinned reference
# decoders need, under the qemu that image.sh staged beside the build.
#
#   image-host.sh SCRATCH_DIR/image-ARCH
#
# image.sh runs the programs inside its image, which has qemu and the cross compiler but no container engine, so every
# comparison against a reference is skipped there and no verifier runs.  This runs the same programs - the files
# image.sh built, checked against the SHA-256 it took of each - with the engine in reach, so the oracle comparisons
# run exactly as in a native `make test`: the program, under qemu, asks tools/oracle/oracle-exec through the shell,
# and the shell, the engine and the reference are this machine's own.  Then `make test-verify` runs the verifiers,
# with the library's three tools (resample_tool, dump_ico_raster, dump_webp_raster) replaced by stand-ins that run the
# foreign ones under the same qemu.  Nothing is compiled here, and the run fails if any build file changes.
#
# Needs: bash, python3, make, sha256sum, file, and the container engine (GHOTI_CONTAINER_ENGINE, default docker).  The
# scratch directory must be at the path image.sh was given (SCRATCH=...).
#
# Two controls run first, over the programs that compare with a reference: with the engine named as one that does not
# exist and GIMG_ORACLE_REQUIRED=0, every comparison must skip - which names the comparisons, and the table counts
# them - and with oracles required (the default) every sentinel must fail.  Then everything runs with oracles
# required.  Exit status: 0 only if the controls behaved, every program passed with no oracle test skipped, and every
# verifier passed.
set -u
set -o pipefail

S="${1:?usage: image-host.sh SCRATCH_DIR/image-ARCH}"
S=$(cd "$S" && pwd) || exit 2
H="$S/host"
[ -f "$H/env" ] || { echo "image-host.sh: $H/env is missing: stage with IMAGE_XARCH_STAGE=1 image.sh first" >&2; exit 2; }
# shellcheck disable=SC1091
. "$H/env"
TMO="${IMAGE_XARCH_TIMEOUT:-5400}"
LOGS="$S/logs/host"
mkdir -p "$LOGS"
fail() { printf '\nimage-host.sh: FAIL: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
heading() { printf '\n=== %s ===\n' "$*"; }

heading "What is being run ($ARCH)"
( cd "$S" && sha256sum --quiet -c host/manifest.sha256 ) || fail "a staged file is not the one image.sh built"
say "  $(wc -l < "$H/manifest.sha256") staged files match their SHA-256"
got=$("$H/qemu" -L "$H/sysroot" "$H/probe") || fail "the staged qemu does not run the $ARCH probe"
[ "$got" = "$((WORD / 8)) $((WORD / 8)) $ENDIAN" ] || fail "the probe says '$got', not '$((WORD / 8)) $((WORD / 8)) $ENDIAN'"
if "$H/probe" >/dev/null 2>&1; then fail "the $ARCH probe ran without qemu: it is not foreign"; fi
say "  probe: $ENDIAN-endian, size_t is $((WORD / 8)) bytes under the staged qemu, and does not run without it"
say "  compiler recorded by the build: $COMPILER"
ENGINE="${GHOTI_CONTAINER_ENGINE:-docker}"
command -v "$ENGINE" >/dev/null 2>&1 || fail "no container engine ($ENGINE) here"

cd "$SRC/image" || fail "no $SRC/image"
export PKG_CONFIG_PATH="$P/share/pkgconfig"
MK=(make --no-print-directory PREFIX="$P" CC="$TRIPLE-gcc" CXX="$TRIPLE-g++")
run_q() { timeout -k 10 "$TMO" "$H/qemu" -L "$H/sysroot" "$@"; }
export GIMG_IMAGE_ROOT="$SRC/image" LOCPATH="$LOC" LD_LIBRARY_PATH="$P/lib/ghoti.io:$LIBDIR"
unset GIMG_ORACLE_REQUIRED GIMG_ORACLE_RECORD GIMG_ORACLE_REPLAY

heading "test-run's own check"
"${MK[@]}" test-run-check TEST_COMPILER='(GCC) 14.2.0' > "$LOGS/check-wrong.log" 2>&1 \
  && fail "test-run-check accepted the tree for a compiler that did not build it"
grep -q 'built by another compiler' "$LOGS/check-wrong.log" || { cat "$LOGS/check-wrong.log"; fail "test-run-check refused for another reason"; }
"${MK[@]}" test-run-check TEST_COMPILER="$COMPILER" > "$LOGS/check.log" 2>&1 || { cat "$LOGS/check.log"; fail "test-run-check refused the build"; }
say "  refused for '(GCC) 14.2.0', accepted for '$COMPILER': $(grep '^### test-run:' "$LOGS/check.log")"

heading "Test inputs (the engine builds the oracle tools and data)"
# Without the cross compiler's name: test-inputs builds nothing of the library, and what it does build (the oracle
# tools) is built inside the reference images.
make --no-print-directory PREFIX="$P" test-inputs > "$LOGS/test-inputs.log" 2>&1 || { tail -30 "$LOGS/test-inputs.log" >&2; fail "make test-inputs failed"; }
say "  done"
touch "$LOGS/.start"

# The programs whose source defines a sentinel: the ones that compare with a reference. $(info) and not echo: each
# pair is "source|name", and echo would hand the shell its "|".
pairs=$(echo 'print-%: ; @: $(info $($*))' | "${MK[@]}" -s -f Makefile -f - print-TEST_PAIRS 2>/dev/null)
oracle_progs=""
for pair in $pairs; do
  src=${pair%%|*}; name=${pair##*|}
  grep -q 'ORACLE_SENTINEL(' "$src" 2>/dev/null && oracle_progs="$oracle_progs $name"
done
for t in $oracle_progs; do
  case " $SEL " in *" $t "*) ;; *) fail "$t compares with a reference and was not built" ;; esac
done
say "  programs that compare with a reference:$oracle_progs"

# The tests a program printed as skipped, one name per line.
skipped_of() { grep -a -E '^\[  SKIPPED \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+$' "$1" | sed 's/^\[  SKIPPED \] //' | sort -u; }
passed_of() { local n; n=$(sed -n 's/^\[  PASSED  \] \([0-9]*\) tests\?\..*/\1/p' "$1" | tail -1); echo "${n:-0}"; }
failed_of() { grep -a -E '^\[  FAILED  \] [A-Za-z0-9_/]+\.[A-Za-z0-9_/]+' "$1" | sed 's/^\[  FAILED  \] //; s/ .*//' | sort -u; }

heading "Control: an unreachable engine"
: > "$LOGS/oracle-tests.txt"
for t in $oracle_progs; do
  GHOTI_CONTAINER_ENGINE=/nonexistent/engine GIMG_ORACLE_REQUIRED=0 run_q "$LIBDIR/$t" > "$LOGS/census-$t.log" 2>&1
  rc=$?
  [ $rc -eq 0 ] || { tail -20 "$LOGS/census-$t.log" >&2; fail "$t failed with the engine unreachable and GIMG_ORACLE_REQUIRED=0 (exit $rc)"; }
  skipped_of "$LOGS/census-$t.log" | sed "s|^|$t |" >> "$LOGS/oracle-tests.txt"
  GHOTI_CONTAINER_ENGINE=/nonexistent/engine run_q "$LIBDIR/$t" --gtest_filter='*OracleIsReachable' > "$LOGS/required-$t.log" 2>&1
  rc=$?
  ran=$(grep -c '^\[ RUN      \]' "$LOGS/required-$t.log")
  bad=$(failed_of "$LOGS/required-$t.log" | grep -c 'OracleIsReachable$')
  { [ $rc -ne 0 ] && [ "$ran" -gt 0 ] && [ "$bad" -eq "$ran" ]; } \
    || { tail -20 "$LOGS/required-$t.log" >&2; fail "$t: with oracles required and none reachable, $bad of $ran sentinels failed (exit $rc)"; }
  say "  $t: $(grep -c "^$t " "$LOGS/oracle-tests.txt") comparisons skip with GIMG_ORACLE_REQUIRED=0; with oracles required all $ran sentinels fail"
done
noracle=$(wc -l < "$LOGS/oracle-tests.txt")
[ "$noracle" -gt 0 ] || fail "no test skipped with the engine unreachable: the census saw no oracle test"

heading "Running image's tests ($ARCH, oracles required)"
# The directories the encode tests write into, as make test and image.sh make them.
mkdir -p tests/out/png tests/out/jpeg tests/out/bmp tests/out/gif tests/out/ico tests/out/webp tests/out/tiff
fails=(); total=0; ran=0; skips=()
for t in $SEL; do
  bin="$LIBDIR/$t"
  start=$(date +%s)
  run_q "$bin" > "$LOGS/$t.log" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  passed=$(passed_of "$LOGS/$t.log")
  while IFS= read -r line; do [ -n "$line" ] && skips+=("$t $line"); done < <(skipped_of "$LOGS/$t.log")
  if [ $rc -ne 0 ]; then
    grep -a -E -B1 -A8 'Failure|FAILED|Abort|Segmentation|error:' "$LOGS/$t.log" | head -60 >&2
    fails+=("$t: exit $rc after ${secs}s")
    printf '  %-34s FAILED (exit %s, %ss)\n' "$t" "$rc" "$secs"
    continue
  fi
  if [ "$passed" -eq 0 ]; then fails+=("$t: exit 0 having passed no tests"); printf '  %-34s PASSED NOTHING\n' "$t"; continue; fi
  total=$((total + passed)); ran=$((ran + 1))
  printf '  %-34s %5s passed  %5ss\n' "$t" "$passed" "$secs"
done

heading "Oracle tests ($ARCH)"
o_pass=0; o_fail=0; o_skip=0
while read -r prog name; do
  log="$LOGS/$prog.log"
  if grep -a -q -E "^\[  SKIPPED \] $name\$" "$log"; then o_skip=$((o_skip + 1)); say "  SKIPPED $prog $name"
  elif grep -a -q -E "^\[  FAILED  \] $name( |\$)" "$log"; then o_fail=$((o_fail + 1)); say "  FAILED  $prog $name"
  elif grep -a -q -E "^\[       OK \] $name( |\$)" "$log"; then o_pass=$((o_pass + 1))
  else o_fail=$((o_fail + 1)); say "  NOT RUN $prog $name"
  fi
done < "$LOGS/oracle-tests.txt"
say "  $noracle oracle tests: $o_pass passed, $o_fail failed, $o_skip skipped"
[ $((o_fail + o_skip)) -eq 0 ] || fails+=("oracle tests: $o_fail failed, $o_skip skipped with oracles required")

heading "Verifiers ($ARCH, the library's tools under qemu)"
mkdir -p "$H/tools"
for tool in resample_tool dump_ico_raster dump_webp_raster; do
  printf '#!/bin/sh\nLD_LIBRARY_PATH=%q LOCPATH=%q exec %q -L %q %q "$@"\n' \
    "$P/lib/ghoti.io:$LIBDIR" "$LOC" "$H/qemu" "$H/sysroot" "$LIBDIR/$tool" > "$H/tools/$tool"
  chmod +x "$H/tools/$tool"
done
"${MK[@]}" test-verify TEST_COMPILER="$COMPILER" TEST_TOOL_DIR="$H/tools" > "$LOGS/verify.log" 2>&1
vrc=$?
grep -a -E 'verification passed\.|interframe verification passed|Resampler verification passed' "$LOGS/verify.log" | sed 's/\x1b\[[0-9;]*m//g; s/^/  /'
nver=$(grep -a -c 'verification passed\.' "$LOGS/verify.log")
if [ $vrc -ne 0 ]; then
  grep -a -B3 -A25 -E 'FAILED|Error [0-9]|Traceback|\*\*\*' "$LOGS/verify.log" | head -80 >&2
  fails+=("verifiers: make test-verify exit $vrc after $nver passed")
fi

newer=$(find build -newer "$LOGS/.start" -type f \( -name '*.o' -o -name '*.a' -o -name '*.so*' -o -path '*/apps/*' \) | head -5)
[ -z "$newer" ] || fails+=("build files changed during the run: $newer")

say ""
say "$ran of $(wc -w <<<"$SEL") programs passed, $total tests on $ARCH ($ENDIAN-endian, ${WORD}-bit) with the oracles reachable;"
say "oracle tests: $noracle, $o_pass passed, $o_fail failed, $o_skip skipped; verifiers: $nver passed (make test-verify exit $vrc)"
say "${#skips[@]} skipped:"
for s in "${skips[@]+"${skips[@]}"}"; do say "  - $s"; done
if [ ${#fails[@]} -gt 0 ]; then
  say ""; say "FAILURES (${#fails[@]}):"
  for f in "${fails[@]}"; do say "  $f"; done
  exit 1
fi
say "image-host.sh $ARCH: ok"

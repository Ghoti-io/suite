#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# The whole test suites and fuzz corpora of net, certificate-fetch,
# http-server and http-client, for a foreign target under qemu-user.
#
#   net.sh i686        32-bit x86, little-endian (32-bit size_t)
#   net.sh s390x       64-bit, BIG-endian
#   net.sh powerpc     32-bit, BIG-endian (its 64-bit atomics take a lock)
#   net.sh powerpc64   64-bit, BIG-endian
#   net.sh sparc64     64-bit, BIG-endian, strict alignment
#   net.sh aarch64     64-bit, little-endian
#   net.sh all         each of the six in turn; fails if any does
#
# In the image of Containerfile.net, with the directory that holds libs/ and suite/ at /work (read-only)
# and a scratch directory at /scratch:
#
#   podman run --rm -v "$PWD:/work:ro,z" -v /tmp/xnet:/scratch:z \
#     localhost/ghoti-xarch-net:sid-gcc16-gtest bash /work/suite/tools/xarch/net.sh s390x
#
# What it does, per target: proves the compiler makes a foreign binary of the
# right word size and byte order, and that the binary does not run without
# qemu; builds the twelve libraries (cutil, security, unicode, chron,
# certificate, tls, compress, http, net, certificate-fetch, http-server,
# http-client) with their own Makefiles into a prefix in the scratch directory;
# builds every test program, example and fuzz replayer of the last four; runs every test program under qemu, and every fuzz
# corpus through its harness; and then plants defects, each of which must fail
# the test named for it. On a big-endian or a 32-bit target they are ones that
# a 64-bit little-endian machine cannot see: a host-order read and a value cut
# to a size_t. aarch64 is such a machine, so its defects are ordinary ones.
#
# Every program runs even after one has failed, NET_XARCH_JOBS of them at once
# (4), each with NET_XARCH_TIMEOUT seconds (1800). A program that passes no
# test is a failure. The skips are listed with their reasons, and the numbers
# that ran and skipped have to be the ones pinned below: a test that starts to
# skip on a target is a failure, not a smaller pass. NET_XARCH_TESTS, an
# extended regular expression, selects programs by name ("^testServer$"); the
# numbers are then not compared, and the output says so.
# NET_XARCH_PARTS="tests fuzz plants" leaves parts out in the same way.
#
# Left out, by name (LEFT_OUT below): tests that start the test program again
# with execv. The kernel is asked to run a foreign binary there, and it does
# not without qemu, which is what the machinery check has just required.
#
# The clock: the tests are told they are emulated (GNIO_TEST_SLOW,
# GHSRV_TEST_SLOW and GHCLI_TEST_SLOW, NET_XARCH_SLOW, 10), by which a test
# that measures real time multiplies its times or expects less of the speed,
# since a TLS handshake takes a good part of a second under qemu.
#
# What it does not show: qemu-user runs a foreign processor's instructions on
# this machine's kernel. The system calls, the sockets and the memory order
# are the host's, so a missing barrier on aarch64 is not found here.
#
# Exit status: 0 only if everything was built, passed and was counted, and
# every planted defect was caught, on every target asked for.
set -u
set -o pipefail

if [ "${1:-}" = all ]; then
  rc=0
  for a in i686 s390x powerpc powerpc64 sparc64 aarch64; do
    bash "$0" "$a" || rc=1
  done
  [ $rc -eq 0 ] && echo "net.sh all: ok" || echo "net.sh all: FAILED"
  exit $rc
fi

ARCH="${1:-}"
case "$ARCH" in
  i686)      QEMU=qemu-i386;    WORD=32; ORDER=little; ELF="*Intel 80386*" ;;
  s390x)     QEMU=qemu-s390x;   WORD=64; ORDER=big;    ELF="*S/390*" ;;
  powerpc64) QEMU=qemu-ppc64;   WORD=64; ORDER=big;    ELF="*PowerPC64*" ;;
  sparc64)   QEMU=qemu-sparc64; WORD=64; ORDER=big;    ELF="*[Ss][Pp][Aa][Rr][Cc] v9*" ;;
  aarch64)   QEMU=qemu-aarch64; WORD=64; ORDER=little; ELF="*AArch64*" ;;
  powerpc)   QEMU=qemu-ppc;     WORD=32; ORDER=big;    ELF="*PowerPC" ;;
  *) echo "usage: net.sh i686|s390x|powerpc|powerpc64|sparc64|aarch64|all" >&2; exit 2 ;;
esac
TRIPLE=$ARCH-linux-gnu
SYSROOT=/usr/$TRIPLE
WORK="${WORK:-/work}"
JOBS="${JOBS:-$(nproc)}"
RUN="${NET_XARCH_JOBS:-4}"
TMO="${NET_XARCH_TIMEOUT:-1800}"
FILTER="${NET_XARCH_TESTS:-}"
PARTS=" ${NET_XARCH_PARTS:-tests fuzz plants} "
S="${SCRATCH:-/scratch}/net-$ARCH"
P="$S/prefix"
SRC="$S/src"
APPS=build/linux/release/apps
STACK="cutil security unicode chron certificate tls compress http net certificate-fetch http-server http-client"
# The ones whose tests and fuzz corpora are run.
TESTED="net certificate-fetch http-server http-client"
mkdir -p "$P" "$SRC" "$S/shim" "$S/logs"

fail() { printf '\nnet.sh %s: FAIL: %s\n' "$ARCH" "$*" >&2; exit 1; }
heading() { printf '\n=== %s (%s) ===\n' "$*" "$ARCH"; }

for t in ar ranlib nm objdump readelf strip objcopy; do
  ln -sf "$(command -v $TRIPLE-$t)" "$S/shim/$t"
done
export PATH="$S/shim:$PATH"
# The include path by name: the Makefiles give a test's object none for gtest,
# which is a system header where they usually run.
CROSS=(CC=$TRIPLE-gcc CXX=$TRIPLE-g++ "EXTRA_CXXFLAGS=-isystem /usr/src/googletest/googletest/include")
export PKG_CONFIG_PATH="$P/share/pkgconfig:/opt/$ARCH/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PKG_CONFIG_PATH"

elf_ok() { # path: is it an ELF of this target?
  local m
  m=$(readelf -h "$1" 2>/dev/null | sed -n 's/^ *Machine: *//p')
  # shellcheck disable=SC2053
  [[ "$m" == $ELF ]]
}
mk() { local lib="$1"; shift; make -C "$SRC/$lib" "${CROSS[@]}" PREFIX="$P" "$@"; }
names() { # library, make variable
  echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C "$SRC/$1" -f Makefile -f - "${CROSS[@]}" PREFIX="$P" "print-$2" 2>/dev/null
}
errors() { grep -a -E -A3 'error:|undefined reference|No rule to make' "$1" | cut -c1-240 | head -80 >&2; }

heading "Machinery"
cat > "$S/probe.c" <<'EOP'
#include <stdio.h>
#include <stdint.h>
int main(void) {
  const uint16_t one = 1;
  printf("%u %u %s\n", (unsigned)sizeof(void *), (unsigned)sizeof(size_t),
      *(const uint8_t *)&one ? "little" : "big");
  return 0;
}
EOP
$TRIPLE-gcc -o "$S/probe" "$S/probe.c" || fail "the cross compiler does not compile"
elf_ok "$S/probe" || fail "the probe is not a $ARCH binary"
got=$($QEMU -L "$SYSROOT" "$S/probe") || fail "qemu does not run the probe"
want="$((WORD / 8)) $((WORD / 8)) $ORDER"
[ "$got" = "$want" ] || fail "the probe says '$got', not '$want'"
if "$S/probe" >/dev/null 2>&1; then fail "the probe ran without qemu: it is not foreign"; fi
$TRIPLE-g++ --version | head -1
echo "  probe: $want under $QEMU, and does not run without it"

heading "Building the stack into $P"
for lib in $STACK; do
  mkdir -p "$SRC/$lib"
  rsync -a --delete --exclude /build --exclude /docs --exclude .git "$WORK/libs/$lib/" "$SRC/$lib/" \
    || fail "could not copy $lib"
done
for lib in $STACK; do
  if [ "$lib" = cutil ]; then # float.h is written by a program of the target
    inc="$SRC/cutil/build/linux/release/include/ghoti.io/cutil"
    gen="$SRC/cutil/$APPS/float_identifier"
    mk cutil "$APPS/float_identifier" >/dev/null 2>&1 || fail "cutil: float_identifier did not build"
    elf_ok "$gen" || fail "float_identifier is not a $ARCH binary"
    f32=$($QEMU -L "$SYSROOT" "$gen" 32) || fail "float_identifier 32 failed"
    f64=$($QEMU -L "$SYSROOT" "$gen" 64) || fail "float_identifier 64 failed"
    mkdir -p "$inc"
    sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" "$SRC/cutil/src/float.h.template" > "$inc/float.h"
  fi
  # -k: with -Wfatal-errors each file stops at its first error, and one failing
  # file must not hide the others.
  mk "$lib" -k -j"$JOBS" all > "$S/logs/build-$lib.log" 2>&1 \
    || { errors "$S/logs/build-$lib.log"; fail "$lib did not build ($S/logs/build-$lib.log)"; }
  mk "$lib" install >> "$S/logs/build-$lib.log" 2>&1 \
    || { tail -30 "$S/logs/build-$lib.log" >&2; fail "$lib did not install"; }
  echo "  $lib"
done
n=0
for so in "$P"/lib/ghoti.io/*.so.*.*.*; do elf_ok "$so" || fail "$so is not a $ARCH object"; n=$((n + 1)); done
[ "$n" -eq 12 ] || fail "the prefix holds $n libraries, not the twelve of the stack"
echo "  $n installed libraries, each a $ARCH object"

heading "Building the test programs, examples and fuzz replayers"
declare -A TESTS REPLAYS
for lib in $TESTED; do
  all=$(names $lib TEST_NAMES); REPLAYS[$lib]=$(names $lib FUZZ_REPLAYS)
  [ -n "$all" ] && [ -n "${REPLAYS[$lib]}" ] || fail "$lib's Makefile names no test programs or no fuzz replayers"
  sel=$all; [ -n "$FILTER" ] && sel=$(tr ' ' '\n' <<<"$all" | grep -E "$FILTER" | tr '\n' ' ')
  TESTS[$lib]=$sel
  targets=(); for t in $sel; do targets+=("./$APPS/$t"); done
  # shellcheck disable=SC2086
  mk $lib -k -j"$JOBS" ${targets[@]+"${targets[@]}"} ${REPLAYS[$lib]} examples > "$S/logs/build-$lib-tests.log" 2>&1 \
    || { errors "$S/logs/build-$lib-tests.log"; fail "$lib's test programs, examples or replayers did not build"; }
  for f in ${targets[@]+"${targets[@]}"} ${REPLAYS[$lib]}; do
    elf_ok "$SRC/$lib/$f" || fail "$lib/$f is not a $ARCH binary: refusing to run it as one"
  done
  echo "  $lib: $(wc -w <<<"$sel") test programs, $(wc -w <<<"${REPLAYS[$lib]}") fuzz replayers, and the examples"
done

# One program, from its library's directory so that the test data is found:
# library, log, program, arguments. The status and the seconds go to LOG.rc.
one() {
  local lib="$1" log="$2" at rc; shift 2
  cd "$SRC/$lib" || return 1
  at=$(date +%s)
  GNIO_TEST_SLOW="$SLOW" GHSRV_TEST_SLOW="$SLOW" GHCLI_TEST_SLOW="$SLOW" timeout -k 10 "$TMO" "$QEMU" -L "$SYSROOT" -E LD_LIBRARY_PATH="$P/lib/ghoti.io" "$@" > "$log" 2>&1
  rc=$?
  echo "$rc $(($(date +%s) - at))" > "$log.rc"
  echo "    $(basename "$log") ended: exit $rc" # as they end, to see where a slow run is
}
export -f one
SLOW="${NET_XARCH_SLOW:-10}"
export SRC TMO QEMU SYSROOT P SLOW

LEFT_OUT="DialLoop.AConnectionWithNoMemoryForItsBuffersIsNotHandedOver
Inherited.AProgramStartedByExecServesWhatItInherits
TlsEndpoint.OldContextsServeThroughAPoisoningAllocator"

# Ran and skipped, per target and library. A test added to any of them
# changes its lines here; one that starts to skip has to say why in its own text
# first. The skips are what needs a fiber, which cutil has on arm64 only of
# these, and one or two of net's that need a 64-bit size_t or no fibers.
pinned() {
  case "$ARCH/$1" in
    i686/net | powerpc/net) echo "801 23" ;;
    s390x/net | powerpc64/net) echo "801 22" ;;
    # qemu-sparc64 has no SO_BUF_LOCK, so two more of net's skip there.
    sparc64/net) echo "801 24" ;;
    aarch64/net) echo "801 5" ;;
    */certificate-fetch) echo "184 0" ;;
    aarch64/http-server) echo "1405 0" ;;
    */http-server) echo "1355 52" ;;
    aarch64/http-client) echo "552 0" ;;
    */http-client) echo "546 1" ;;
    *) echo "none" ;;
  esac
}

fails=()
if [[ "$PARTS" == *" tests "* ]]; then
  for lib in $TESTED; do
    heading "Running $lib's tests"
    d="$S/logs/$lib"; rm -rf "$d"; mkdir -p "$d"
    if [ $lib = net ]; then
      for t in $LEFT_OUT; do
        grep -rqE "^TEST\(${t%.*}, ${t#*.}\)" "$SRC/net/tests/unit" || fails+=("$t is left out and is no test of net's")
        echo "  left out, since it starts itself again: $t"
      done
    fi
    for t in ${TESTS[$lib]}; do printf '%s\0%s\0%s\0%s\0' "$lib" "$d/$t" "./$APPS/$t" "--gtest_filter=-${LEFT_OUT//$'\n'/:}"; done \
      | xargs -0 -r -n4 -P"$RUN" bash -c 'one "$@"' _
    ran=0; skipped=0
    for t in ${TESTS[$lib]}; do
      read -r rc secs < "$d/$t.rc" || { rc=none; secs=0; }
      r=$(sed -n 's/^\[==========\] \([0-9]*\) tests\{0,1\} from .* ran.*/\1/p' "$d/$t" | tail -1); r=${r:-0}
      s=$(sed -n 's/^\[  SKIPPED \] \([0-9]*\) tests\{0,1\}, .*/\1/p' "$d/$t" | tail -1); s=${s:-0}
      ran=$((ran + r)); skipped=$((skipped + s))
      if [ "$rc" != 0 ]; then
        fails+=("$lib $t: exit $rc after ${secs}s")
        printf '  %-26s FAILED (exit %s, %ss)\n' "$t" "$rc" "$secs"
        grep -a -vE '^\[(==|--| RUN|       OK|  SKIPPED)' "$d/$t" | head -60
        tail -2 "$d/$t"
      elif [ "$r" -eq 0 ]; then
        fails+=("$lib $t: exit 0 having run no tests")
      else
        printf '  %-26s %5s ran %4s skipped %5ss\n' "$t" "$r" "$s" "$secs"
      fi
    done
    echo "$lib on $ARCH: $ran tests ran, $skipped of them skipped:"
    cat "$d"/*[!c] | awk '/^\[ RUN/ {t = $4} /: Skipped$/ {getline why; print "  - " t ": " why}'
    if [ -n "$FILTER" ]; then
      echo "  a selection ($FILTER): the numbers are not compared"
    elif [ "$ran $skipped" != "$(pinned $lib)" ]; then
      fails+=("$lib: $ran ran and $skipped skipped, pinned: $(pinned $lib)")
    fi
  done
fi

if [[ "$PARTS" == *" fuzz "* ]]; then
  heading "Replaying the fuzz corpora"
  for lib in $TESTED; do
    d="$S/logs/$lib-fuzz"; rm -rf "$d"; mkdir -p "$d"
    for r in ${REPLAYS[$lib]}; do
      name=$(basename "$r"); name=${name#replay_}
      mapfile -t inputs < <(cd "$SRC/$lib" && find "tests/fuzz/corpus/$name" -type f 2>/dev/null | sort)
      [ ${#inputs[@]} -gt 0 ] || { fails+=("$lib $name: no corpus files"); continue; }
      one "$lib" "$d/$name" "$r" "${inputs[@]}"
      read -r rc secs < "$d/$name.rc"
      if [ "$rc" = 0 ] && grep -q "^replay: ${#inputs[@]} inputs, every invariant held" "$d/$name"; then
        printf '  %-26s %5s inputs %17ss\n' "$name" "${#inputs[@]}" "$secs"
      else
        fails+=("$lib fuzz $name: exit $rc after ${secs}s")
        printf '  %-26s FAILED (exit %s, %ss)\n' "$name" "$rc" "$secs"; tail -10 "$d/$name"
      fi
    done
  done
fi

# A copy of a library with one line changed, whose named test must fail.
plant() {              # library, file, anchor, in its place, program, test
  local lib="$1" d="$S/src/planted" log="$S/logs/planted" rc
  rm -rf "$d"; cp -a "$SRC/$lib" "$d" || fail "cannot copy $lib"
  A="$3" B="$4" perl -0pi -e '$n = s/\Q$ENV{A}\E/$ENV{B}/g; END { exit($n == 1 ? 0 : 1) }' "$d/$2" \
    || fail "the anchor of a planted defect is not in $lib/$2 exactly once"
  mk planted -j"$JOBS" "./$APPS/$5" > "$S/logs/build-planted.log" 2>&1 \
    || { errors "$S/logs/build-planted.log"; fail "a planted copy of $lib did not build"; }
  one planted "$log" "./$APPS/$5" > /dev/null
  read -r rc _ < "$log.rc"
  if [ "$rc" != 0 ] && grep -qE "^\[  FAILED  \] $6( |\$)" "$log"; then
    echo "  caught: $lib/$2: $6"
  else
    fails+=("a planted defect in $lib/$2 was NOT caught by $6 (exit $rc)"); tail -5 "$log"
  fi
}
if [[ "$PARTS" == *" plants "* ]]; then
  heading "Controls: planted defects, each of which must be caught"
  # shellcheck disable=SC2016
  be16='return (uint16_t)((p[0] << 8) | p[1]);'
  get=$'  uint32_t value;\n  memcpy(&value, (const char *)timeouts + n->offset, sizeof value);\n  *out_value = value;'
  if [ $ORDER = big ]; then
    # Both are right on a little-endian machine and pass every test there.
    plant net src/proxy/proxy.c "$be16" 'uint16_t v; memcpy(&v, p, sizeof v); return __builtin_bswap16(v);' \
      testProxy ProxyFromASender.Version2OverIPv4
    plant http-server src/core/settings.c "$get" \
      $'  *out_value = 0;\n  memcpy(out_value, (const char *)timeouts + n->offset, sizeof(uint32_t));' \
      testTimeouts Timeouts.EveryFieldIsReachedByName
  else
    plant net src/proxy/proxy.c "$be16" 'return (uint16_t)((p[1] << 8) | p[0]);' \
      testProxy ProxyFromASender.Version2OverIPv4
  fi
  if [ $WORD = 32 ]; then
    # Right where a size_t has 64 bits, and passes every test there.
    plant http-server src/core/settings.c 'if ((uint64_t)field != value) {' 'if (field != (size_t)value) {' \
      testLimits Limits.ByNameSetRefusesWhatTheFieldCannotHold
  elif [ $ORDER = little ]; then
    plant http-server src/core/settings.c "$get" $'  *out_value = 0;' testTimeouts Timeouts.EveryFieldIsReachedByName
  fi
fi

echo
if [ ${#fails[@]} -gt 0 ]; then
  echo "FAILURES on $ARCH (${#fails[@]}):"
  printf '  %s\n' "${fails[@]}"
  exit 1
fi
echo "net.sh $ARCH: ok"

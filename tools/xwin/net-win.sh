#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Runs INSIDE the mingw image (through m1-win.sh, which sources m1-env.sh
# first), with the scratch tree at /w. See net.sh.
#
# What a green run means:
#  1. The twelve libraries, all the examples of net, certificate-fetch,
#     http-server and http-client and all of their test programs compile and link for win64 with their own Makefiles
#     and -Werror, and the four DLLs export what __declspec(dllexport) names.
#  2. Every test program of the four ran under wine and passed. The numbers that
#     ran and skipped are the pinned ones, each skip is listed with its reason,
#     and no test the sources name is missing but the two kinds named below.
#  3. The version examples ran. toyline, echo_server and fit_server each
#     listened, answered a request and ended with status 0 when told to stop:
#     toyline by the end of its input, the other two by Ctrl+C on a console.
#     dial got its line back from echo_server.
#  4. Three planted defects were each caught: one in net and one in
#     http-server by the test named for it, one in the servers' console handler
#     by the examples.
#
# What it does not mean: wine is not Windows. AcceptEx, ConnectEx, the
# completion port, the socket options, the resolver and the clocks are wine's,
# over this machine's kernel. Ctrl+Break is not tried, since wine 10 gives it
# to no handler, and neither is what a program gets when its console is closed,
# the user logs off or Windows shuts down, which nothing here can produce.
set -u
P=$WPREFIX
APPS=build/win64/release/apps
# Four compilers at once: the largest test programs take most of a gigabyte each.
J=4
PARTS=" ${NET_XWIN_PARTS:-tests examples plants} "

die() { echo "net-win: $*" >&2; exit 2; }
bad=()

if [ ! -f $P/lib/libgtest.a ]; then
  mkdir -p /w/gt-build && cd /w/gt-build || exit 2
  G=/gt/googletest
  g++ -std=c++20 -O1 -I$G -I$G/include -c $G/src/gtest-all.cc -o gtest-all.o &&
  ar rcs libgtest.a gtest-all.o || exit 2
  mkdir -p $P/lib $P/include $P/share/pkgconfig
  cp libgtest.a $P/lib/ && cp -r $G/include/gtest $P/include/
  printf 'Name: gtest\nDescription: gtest\nVersion: 1.16.0\nLibs: -L%s/lib -lgtest\nCflags: -I%s/include\n' \
    $P $P > $P/share/pkgconfig/gtest.pc
fi

# -k: with -Wfatal-errors each file stops at its first error, and one failing
# file must not hide the others.
errors() { grep -aE -A3 'error:|undefined reference|No rule to make' "$1" | grep -avE '^(x86_64|g\+\+|cc) ' | cut -c1-240 | head -"${2:-60}" >&2; }
build() {              # $1 = library
  echo "=== $1, for win64, with its own Makefile"
  cd /w/$1 || exit 2
  make -k -j$J PREFIX=$P all > /w/logs/$1.build.log 2>&1 \
    || { errors /w/logs/$1.build.log; die "$1 did not build (/w/logs/$1.build.log)"; }
  make install PREFIX=$P > /w/logs/$1.install.log 2>&1 \
    || { tail -20 /w/logs/$1.install.log >&2; die "$1 did not install"; }
}
names() {              # $1 = library, $2 = make variable
  echo 'print-%: ; @echo $($*)' | make -s --no-print-directory -C /w/$1 -f Makefile -f - PREFIX=$P print-$2 2>/dev/null
}
for l in cutil security unicode chron certificate tls compress http net certificate-fetch http-server http-client; do build $l; done
for l in net certificate-fetch http-server http-client; do
  t=$(names $l TEST_EXECUTABLES); [ -n "$t" ] || die "$l's Makefile names no test programs"
  ( cd /w/$l && make -k -j$J PREFIX=$P $t examples ) > /w/logs/$l.tests.build.log 2>&1 \
    || { errors /w/logs/$l.tests.build.log 150; bad+=("$l's tests or examples did not build"); }
  echo "$l: $(wc -w <<<"$t") test programs, examples: $(cd /w/$l/$APPS/examples && echo *.exe)"
done
[ ${#bad[@]} -eq 0 ] || die "${bad[*]}"

# Without one export directive the linker exports everything, and a Windows arm
# of the API macro that was not taken would not show in anything below.
dll() {                # $1 = library, $2 = its functions' prefix, $3 = the least it may export
  local n
  find /w/$1/build/win64/release/objects -path '*tests*' -prune -o -name '*.o' -print0 \
    | xargs -0 x86_64-w64-mingw32-objdump -s -j .drectve 2>/dev/null | grep -q export \
    || die "no object of $1 has an export directive"
  n=$(x86_64-w64-mingw32-objdump -p $(ls /w/$1/$APPS/*.dll | head -1) | grep -c "$2")
  echo "$1's DLL exports $n functions"
  [ "$n" -ge $3 ] || die "$1's DLL exports only $n functions"
}
dll net ghotiio_net_0_gnio_ 50
dll certificate-fetch ghotiio_certificate_fetch_0_gcfetch_ 10
dll http-server ghotiio_http_server_0_ghsrv_ 50
dll http-client ghotiio_http_client_0_ghcli_ 50

one() {                # $1 = library, $2 = program, $3 = log; the status is left in $3.rc
  cd /w/$1 || return 1
  timeout -k 10 $NET_XWIN_TIMEOUT ./$2 > $3 2>&1; echo $? > $3.rc
}
export -f one; export NET_XWIN_TIMEOUT=${NET_XWIN_TIMEOUT:-600}
# Ran and skipped. A test added to any of them changes its line here; one
# that starts to skip has to say why in its own text first.
pinned() {             # $1 = library
  case $1 in
    net) echo "792 24" ;;
    certificate-fetch) echo "184 0" ;;
    http-server) echo "1405 12" ;;
    http-client) echo "552 1" ;;
  esac
}
run_tests() {          # $1 = library
  local d=/w/logs/$1.run t n rc ran=0 skipped=0 r s
  rm -rf $d; mkdir -p $d
  for t in $(names $1 TEST_EXECUTABLES); do printf '%s\0%s\0%s\0' $1 $t $d/$(basename $t .exe); done \
    | xargs -0 -n3 -P${NET_XWIN_JOBS:-4} bash -c 'one "$@"' _
  for t in $(names $1 TEST_EXECUTABLES); do
    n=$(basename $t .exe); rc=$(cat $d/$n.rc 2>/dev/null || echo none)
    tr -d '\r' < $d/$n > $d/$n.txt
    r=$(sed -n 's/^\[==========\] \([0-9]*\) tests\{0,1\} from .* ran.*/\1/p' $d/$n.txt | tail -1); r=${r:-0}
    s=$(sed -n 's/^\[  SKIPPED \] \([0-9]*\) tests\{0,1\}, .*/\1/p' $d/$n.txt | tail -1); s=${s:-0}
    ran=$((ran + r)); skipped=$((skipped + s))
    if [ "$rc" != 0 ] || [ "$r" -eq 0 ]; then
      bad+=("$1 $n: exit $rc, $r tests ran")
      echo "--- $1 $n: exit $rc, $r tests ran"
      grep -vE '^\[(==|--| RUN|       OK|  SKIPPED)|fontconfig' $d/$n.txt | head -60
      tail -2 $d/$n.txt
    fi
  done
  echo "$1: $ran tests ran, $skipped of them skipped:"
  cat $d/*.txt | awk '/^\[ RUN/ {t = $4} /: Skipped$/ {getline why; print "  - " t ": " why}'
  [ "$ran $skipped" = "$(pinned $1)" ] || bad+=("$1: $ran ran and $skipped skipped, pinned: $(pinned $1)")
  # A test left out by the preprocessor is no skip and shows nowhere, so every
  # one the sources name has to have run. Left out on purpose: the arms for a
  # build without fibers, which this one has, and sockets passed by number and
  # named in the environment, which Windows does not do. The tests of a listener
  # that another process describes have to have run.
  python3 - /w/$1/tests/unit $d <<'PY' || bad+=("$1 has tests that are not built for Windows")
import glob, re, sys
named, ran = set(), set()
for f in glob.glob(sys.argv[1] + '/*.cpp'):
    named |= {'.'.join(m) for m in re.findall(r'^TEST\(\s*(\w+),\s*(\w+)\s*\)', open(f, encoding='utf-8').read(), re.M)}
for f in glob.glob(sys.argv[2] + '/*.txt'):
    ran |= set(re.findall(r'^\[ RUN      \] (\S+)', open(f, encoding='utf-8', errors='replace').read(), re.M))
left = [t for t in sorted(named - ran) if not re.fullmatch(
    r'Inherited\.(?!AnotherProcessServes|ASharedSocketIsChecked|IsUnsupportedOnWindows).*|Fiber\w*\.NeedsFibers|Fiber\.EveryCallIsUnsupportedWhereThereAreNoFibers', t)]
print('  tests named in the sources: %d; not built for Windows: %s' % (len(named), ', '.join(left) or 'none but those meant to be'))
sys.exit(1 if left or not named else 0)
PY
}
if [[ "$PARTS" == *" tests "* ]]; then
  for l in net certificate-fetch http-server http-client; do echo; echo "=== $l's tests, under wine"; run_tests $l; done
fi
# The examples. Each server is started on a console, answers one request and is
# stopped as its user would stop it (net-console.c); each must exit 0.
serve() {              # $1 = library; the rest are net-console's arguments
  local l=$1 out rc; shift
  out=$(cd /w/$l && WINEPATH="$WINEPATH" timeout -k 10 120 /w/net-console.exe "$@" 2>&1); rc=$?
  out=$(tr -d '\r' <<<"$out")
  echo "$l $(basename "$4") ($1): $(tail -1 <<<"$out")"
  [ $rc -eq 0 ] && return 0
  echo "$out" | head -20; return 1
}
examples() {           # $1 = net's tree, $2 = http-server's; not 0 when one of them failed
  local rc=0 out get='GET /alive HTTP/1.1\r\nHost: one.test\r\nConnection: close\r\n\r\n'
  serve $1 eof 'ECHO hello\r\n' '250 hello' $APPS/examples/toyline.exe --pki tests/data/tls --starttls || rc=1
  serve $2 c "$get" 'HTTP/1.1 200 OK' $APPS/examples/echo_server.exe || rc=1
  serve $2 c "$get" 'HTTP/1.1 200 OK' $APPS/examples/fit_server.exe --tenant one.test=one --stats-port 0 || rc=1
  return $rc
}
if [[ "$PARTS" == *" examples "* ]]; then
  echo; echo "=== the examples, under wine"
  x86_64-w64-mingw32-gcc -std=c17 -Wall -Wextra -Werror -o /w/net-console.exe /tools/xwin/net-console.c -lws2_32 || die "net-console.c did not compile"
  for l in net certificate-fetch http-server http-client; do
    out=$(cd /w/$l && timeout 60 ./$APPS/examples/version.exe 2>&1) && [ -n "$out" ] || bad+=("$l's version example failed")
    echo "$l version: $(tr -d '\r' <<<"$out" | head -1)"
  done
  examples net http-server || bad+=("an example server did not serve and stop")
  # net's client, to http-server's server: what is not HTTP is answered with 400.
  ( cd /w/http-server && timeout 60 ./$APPS/examples/echo_server.exe --port 18080 > /w/logs/dialed.log 2>&1 ) &
  for i in $(seq 50); do grep -q listening /w/logs/dialed.log 2>/dev/null && break; sleep 0.2; done
  out=$(cd /w/net && timeout 30 ./$APPS/examples/dial.exe 127.0.0.1 18080 'not http' 2>&1 | tr -d '\r')
  echo "net dial.exe: $(head -1 <<<"$out")"
  [[ "$out" == "HTTP/1.1 400 "* ]] || bad+=("net's dial example did not get its line back")
fi

# The same tests over a copy with one line changed must fail, and in the test
# written for it, or a green run says nothing.
plant() {              # $1 = library, $2 = file, $3 = anchor, $4 = in its place, $5 = program, $6 = the test (or "examples")
  local d=/w/planted/$1 n
  rm -rf /w/planted; mkdir -p /w/planted && cp -a /w/$1 $d || die "cannot copy $1"
  A="$3" B="$4" perl -0pi -e '$n = s/\Q$ENV{A}\E/$ENV{B}/g; END { exit($n == 1 ? 0 : 1) }' $d/$2 \
    || die "the anchor of a planted defect is not in $1/$2 exactly once"
  local want=$APPS/$5; [ "$6" = examples ] && want=examples
  ( cd $d && make -j$J PREFIX=$P $([ "$6" = examples ] || echo ./)$want ) > /w/logs/planted.build.log 2>&1 \
    || { errors /w/logs/planted.build.log; die "a planted copy of $1 did not build"; }
  if [ "$6" = examples ]; then
    if examples net planted/http-server > /w/logs/planted.log 2>&1; then
      bad+=("a planted defect in $1/$2 was NOT caught by the examples"); return
    fi
    grep -E 'net-console:|status' /w/logs/planted.log | grep -v 'status 0' | head -2
  else
    if ( cd $d && timeout -k 10 $NET_XWIN_TIMEOUT ./$APPS/$5 ) > /w/logs/planted.log 2>&1 \
        || ! tr -d '\r' < /w/logs/planted.log | grep -qE "^\[  FAILED  \] $6( |\$)"; then
      tail -5 /w/logs/planted.log; bad+=("a planted defect in $1/$2 was NOT caught by $6"); return
    fi
  fi
  echo "caught: $1/$2: ${6}"
}
if [[ "$PARTS" == *" plants "* ]]; then
  echo; echo "=== controls: planted defects, each of which must be caught"
  # The Windows arm that copies a listener's handle gives back the caller's own.
  plant net src/server/server.c $'  *out = d;\n#else' $'  *out = native;\n#else' testServer.exe \
    ServerAdopt.AnInheritedListenerServes
  # A ticket's identifier is forgotten after half the time it can be replayed in.
  plant http-server src/early/store.c 'return 2 * (uint64_t)s->window_s + 2;' 'return (uint64_t)s->window_s + 2;' testEarly_store.exe \
    EarlyStore.AnEntryIsKeptTwiceTheWindowAndTwoSeconds
  # The console's handler takes the event and tells nobody.
  plant http-server examples/options.h '  SetEvent(opt_stop_event);' '' - examples
fi
if [ ${#bad[@]} -gt 0 ]; then
  echo; echo "FAILURES (${#bad[@]}):"; printf '  %s\n' "${bad[@]}"; exit 1
fi
echo; echo PASS

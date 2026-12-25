#!/bin/bash
# Runs INSIDE ghoti-cross-mingw64:deb13 (through m1-win.sh, which sources
# m1-env.sh first), with the scratch tree at /w. See certificate.sh.
set -u
P=$WPREFIX
APPS=build/win64/release/apps

die() { echo "certificate-win: $*" >&2; exit 2; }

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

build() {              # $1 = library
  echo "=== $1, for win64, with its own Makefile"
  cd /w/$1 || exit 2
  make -j4 PREFIX=$P all > /w/logs/$1.build.log 2>&1 \
    || { tail -30 /w/logs/$1.build.log >&2; die "$1 did not build (/w/logs/$1.build.log)"; }
  make install PREFIX=$P > /w/logs/$1.install.log 2>&1 \
    || { tail -20 /w/logs/$1.install.log >&2; die "$1 did not install"; }
}
build cutil
build security
build unicode
build certificate

cd /w/certificate || exit 2
for f in $APPS/libghoti.io-certificate-0.dll $APPS/libghoti.io-certificate-0.a; do
  [ -f "$f" ] || die "$f was not built"
done
file $APPS/libghoti.io-certificate-0.dll | cut -c1-100
# The export directive is what __declspec(dllexport) writes; a Linux object
# has none, so this is the check that the Windows arm of the macros was built.
x86_64-w64-mingw32-objdump -s -j .drectve build/win64/release/objects/der/der.o | grep -q 'export' \
  && echo "der.o carries -export: directives (the dllexport arm was compiled)" \
  || die "der.o has no export directives: the Windows arm of GCERT_API was not built"
exports=$(x86_64-w64-mingw32-objdump -p $APPS/libghoti.io-certificate-0.dll | grep -c 'ghotiio_certificate_0_gcert_')
echo "the DLL exports $exports gcert functions"
[ "$exports" -ge 20 ] || die "the DLL exports only $exports gcert functions"

# $3 is the number of tests that skip themselves under wine: in certificate,
# CrlOracle.WriteThePopulations, which writes the CRL oracle's inputs only when
# GCERT_CRL_ORACLE_DIR names a directory (the oracle sets it; make test does
# not), and the two MlDsaNoMemory tests, which make verification fail with a
# linker wrap that only the Linux link has. A skip is counted and must be exactly that many, so that
# a test that starts skipping under wine is a failure rather than a smaller pass.
run_tests() {          # $1 = library, $2 = the count it must be, $3 = the skips it must have
  cd /w/$1 || exit 2
  make PREFIX=$P test TEST_GATES= > /w/logs/$1.test.log 2>&1
  local rc=$?
  grep -E '^\[  (PASSED|FAILED|SKIPPED)  ?\]|tests? ran' /w/logs/$1.test.log | grep -vi fontconfig
  local ran total skipped
  ran=$(grep -h '^\[==========\] [0-9]* tests\? from' /w/logs/$1.test.log | awk '{s += $2} END {print s + 0}')
  total=$(grep -h '^\[  PASSED  \]' /w/logs/$1.test.log | awk '{s += $4} END {print s + 0}')
  skipped=$(grep -h '^\[  SKIPPED \] [0-9]* tests\?' /w/logs/$1.test.log | awk '{s += $4} END {print s + 0}')
  echo "$1: tests ran: $ran, passed: $total, skipped: $skipped, make test rc=$rc"
  [ $rc -eq 0 ] && [ "$total" -gt 0 ] && [ $((total + skipped)) -eq "$ran" ] \
    || { tail -30 /w/logs/$1.test.log; die "$1's unit tests did not all pass under wine"; }
  [ "$skipped" -eq "$3" ] || die "$1 skipped $skipped tests, expected $3"
  [ "$ran" -eq "$2" ] || die "$1 ran $ran tests, expected $2: a binary was skipped or added"
}

echo
echo "=== certificate's unit tests, under wine (make test, the gates cleared: they are Linux's)"
run_tests certificate 580 3
if [ "${WITH_SECURITY:-0}" = 1 ]; then
  echo
  echo "=== security's unit tests, under wine"
  # The skips are tests of AES instruction paths the processor does not have, and
  # tests that need Linux. 21 is an x86-64 processor with AES-NI; one
  # without it skips more, and the number here is then to be set for it.
  run_tests security 239 21
fi

echo
echo "=== the control: a conversion that turns a failed signature into success"
d=/w/certificate-planted
rm -rf $d; mkdir -p $d && (cd /w/certificate && tar cf - --exclude=./build .) | (cd $d && tar xf -) || die "cannot copy the tree"
f=$d/src/core/sec_result.h
grep -q 'return GCERT_ERR_MISMATCH;' $f || die "the anchor for the planted defect is not in sec_result.h (stale patch)"
sed -i 's|return GCERT_ERR_MISMATCH;|return GCERT_OK;|' $f
cmp -s $f /w/certificate/src/core/sec_result.h && die "the planted copy equals the original"
( cd $d && make -j4 PREFIX=$P all > /w/logs/certificate-planted.build.log 2>&1 ) \
  || { tail -20 /w/logs/certificate-planted.build.log >&2; die "the planted copy did not build"; }
( cd $d && make PREFIX=$P test TEST_GATES= > /w/logs/certificate-planted.test.log 2>&1 )
if [ $? -eq 0 ]; then
  die "the planted defect was NOT caught: the tests pass over a conversion that accepts a bad signature"
fi
grep -E '^\[  FAILED  \] [A-Za-z]' /w/logs/certificate-planted.test.log | head -3
echo "caught: the same run fails over the planted copy"
echo
echo "PASS"

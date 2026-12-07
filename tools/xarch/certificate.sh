#!/bin/bash
# SPDX-License-Identifier: LGPL-3.0-only
#
# Builds libghoti.io-certificate for every target in the matrix, and checks
# that every target answers what certificate-probe.c asks of it exactly as the
# host does: every NIST PKITS certificate parsed and its extendedKeyUsage
# walked, every subject compared with every issuer and subject (RFC 5280
# section 7.1, RFC 4518), and every PKITS end-entity certificate built to the
# PKITS anchor under four sets of RFC 5280 section 6.1 policy inputs, with name
# constraints applied, each path's result, reason, intermediates and policy set
# printed. tls.sh compiles certificate whole on the same targets but reaches
# only the chains its own handshakes verify; this reaches name comparison,
# policy processing and name constraints across the whole PKITS set.
#
# Run it in the ghoti-xarch image, from the directory holding suite/ and libs/,
# with the four libraries staged as committed at /deps and the PKITS
# certificates at /pkits (suite/tools/xarch/certificate-host.sh does all three):
#
#   podman run --rm -v "$PWD:/work:ro,z" -v /tmp/certificate-xarch/deps:/deps:ro,z \
#     -v "$PWD/libs/certificate/tools/pkits/data/certs:/pkits:ro,z" \
#     ghoti-xarch:sid-gcc16 bash /work/suite/tools/xarch/certificate.sh
#
# What it does, in order:
#
#   1. Checks the machinery: the aarch64 probe is an aarch64 ELF, does not run
#      on this host without qemu, and under qemu it does. A foreign result that
#      was quietly the host's would pass everything below.
#   2. For each target, compiles ALL the sources of cutil, security, unicode and
#      certificate, each with its own library's flags and -Werror (the flags
#      tls.sh uses), links certificate-probe.c against the objects, runs it
#      under qemu-user (the host's directly), and requires its output to be
#      IDENTICAL to the host's, byte for byte, apart from the sizeof line. The
#      host's run must have measured what it says: at least 400 certificates
#      parsed, at least 100 chains accepted and some refused, a policy set and
#      an extendedKeyUsage purpose printed.
#   3. Plants a defect in one target's copy of certificate's sources (RFC 4518
#      case folding of ASCII name values left out, policyMappings ignored,
#      excluded name-constraint subtrees ignored, and an extendedKeyUsage walk
#      that skips its first purpose), each built for aarch64 against that
#      target's other objects, and requires the probe's output to DIFFER from
#      the host's. A comparison that has never been seen to fail may be
#      comparing nothing.
#
# What it cannot show, and does not claim: the unit tests are gtest binaries
# and the image has no cross C++ library, so this is the probe and not
# `make test`; the sanitizers do not run under qemu-user; and qemu-user is not
# hardware. Exit status 0 only if every target matched the host and every
# planted build did not.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/targets.sh"
DEPS=${DEPS:-/deps}
PKITS=${PKITS:-/pkits}
for l in cutil security unicode certificate; do
  [ -d "$DEPS/$l/src" ] || { echo "certificate.sh: no $DEPS/$l/src (certificate-host.sh stages the libraries as committed)" >&2; exit 2; }
done
CUTIL=$DEPS/cutil SECURITY=$DEPS/security UNICODE=$DEPS/unicode CERT=$DEPS/certificate
[ "$(ls "$PKITS" 2>/dev/null | wc -l)" -ge 400 ] ||
  { echo "certificate.sh: no PKITS certificates at $PKITS (run libs/certificate/tools/pkits/fetch.sh)" >&2; exit 2; }
B=${B:-/tmp/xarch-certificate}
case "$B" in
  /*) ;;
  *) echo "certificate.sh: B must be an absolute path, got '$B'" >&2; exit 2 ;;
esac
case "$B" in
  ""|/|/tmp|/tmp/|/work|/work/*|"$HOME"|"$HOME"/)
    echo "certificate.sh: refusing B='$B' (it is deleted and recreated)" >&2; exit 2 ;;
esac
rm -rf "$B"
mkdir -p "$B/include/ghoti.io/cutil" "$B/include/ghoti.io/security" "$B/include/ghoti.io/unicode" \
  "$B/include/ghoti.io/certificate"
gen() {
  cat > "$B/include/ghoti.io/$1/libver_gen.h" <<H
#ifndef $2
#define $2
#define GHOTIIO_$3_NAME ghotiio_$1_xarch
#define GHOTIIO_$3_VERSION "0.0.0-xarch"
#define GHOTIIO_$3_VERSION_MAJOR 0
#define GHOTIIO_$3_VERSION_MINOR 0
#define GHOTIIO_$3_VERSION_PATCH 0
#endif
H
}
gen cutil GHOTIIO_CUTIL_LIBVER_GEN_H CUTIL
gen security GHOTI_IO_GSEC_LIBVER_GEN_H SECURITY
gen unicode GHOTI_IO_GUNI_LIBVER_GEN_H UNICODE
gen certificate GHOTI_IO_GCERT_LIBVER_GEN_H CERTIFICATE
DEPINC="-I $CUTIL/include -I $SECURITY/include -I $UNICODE/include -I $CERT/include"
CUFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wno-error=maybe-uninitialized -Wno-error=unused-function -Wfatal-errors -std=c17 -D_FILE_OFFSET_BITS=64 -O2 -g -fvisibility=hidden -DGHOTIIO_CUTIL_BUILD"
SEFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wno-error=type-limits -Wfloat-conversion -fstrict-aliasing -Wstrict-aliasing=1 -Wno-error=unused-function -Wfatal-errors -std=c17 -O2 -g -fvisibility=hidden -DGSEC_BUILD"
UNFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wfloat-conversion -fstrict-aliasing -Wstrict-aliasing=1 -Wno-error=unused-function -Wfatal-errors -std=c17 -O2 -g -fvisibility=hidden -DGUNI_BUILD"
CEFLAGS="-pedantic-errors -Wall -Wextra -Werror -Wno-error=type-limits -Wfloat-conversion -fstrict-aliasing -Wstrict-aliasing=1 -Wno-error=unused-function -Wfatal-errors -std=c17 -O2 -g -fvisibility=hidden -DGCERT_BUILD"
JOBS=${JOBS:-$(nproc)}

compile_tree() {   # LIB FLAGS INCLUDES OBJDIR CC ROOT
  local lib=$1 fl=$2 inc=$3 od=$4 cc=$5 root=$6 f rel o bad=0
  mkdir -p "$od"
  for f in $(find "$root/src" -name '*.c' ! -name '*.template.c' ! -name float_identifier.c | sort); do
    rel=${f#$root/src/}
    o=$od/$lib-$(echo "$rel" | tr / _ | sed 's/\.c$/.o/')
    while [ "$(jobs -r | wc -l)" -ge "$JOBS" ]; do wait -n; done
    ( $cc $fl $inc -I "$root/src" -c "$f" -o "$o" > "$o.log" 2>&1 || { echo "FAIL $lib $rel"; head -8 "$o.log"; touch "$o.failed"; } ) &
  done
  wait
  ls "$od"/$lib-*.failed >/dev/null 2>&1 && bad=1
  return $bad
}

build_deps() {     # NAME CC [QEMU]: the three dependencies -> $B/NAME/deps
  local name=$1 cc=$2 qemu=${3:-} d=$B/$1 f32 f64
  mkdir -p "$d/include/ghoti.io/cutil" "$d/deps"
  $cc -std=c17 -O2 "$CUTIL/src/float_identifier.c" -o "$d/float_identifier" || return 1
  f32=$(xarch_run "$name" "$qemu" "$d/float_identifier" 32) || return 1
  f64=$(xarch_run "$name" "$qemu" "$d/float_identifier" 64) || return 1
  [ -n "$f32" ] && [ -n "$f64" ] || return 1
  sed "s/FLOAT32/$f32/; s/FLOAT64/$f64/" "$CUTIL/src/float.h.template" > "$d/include/ghoti.io/cutil/float.h"
  local inc="$DEPINC -I $d/include -I $B/include"
  compile_tree cutil "$CUFLAGS" "$inc" "$d/deps" "$cc" "$CUTIL" &&
  compile_tree security "$SEFLAGS" "$inc" "$d/deps" "$cc" "$SECURITY" &&
  compile_tree unicode "$UNFLAGS" "$inc" "$d/deps" "$cc" "$UNICODE"
}

build() {          # NAME CC [CERT-ROOT] [DEPS-FROM] -> $B/NAME/certificate-probe
  local name=$1 cc=$2 root=${3:-$CERT} depsfrom=${4:-$1} d=$B/$1
  mkdir -p "$d/certobj"; rm -f "$d"/certobj/*
  local inc="-I $CUTIL/include -I $SECURITY/include -I $UNICODE/include -I $root/include -I $B/$depsfrom/include -I $B/include"
  compile_tree certificate "$CEFLAGS" "$inc" "$d/certobj" "$cc" "$root" || return 1
  $cc -std=c17 -O2 -g -Wall -Wextra -Werror -D_DEFAULT_SOURCE -D_FILE_OFFSET_BITS=64 $inc "$HERE/certificate-probe.c" \
    "$d"/certobj/*.o "$B/$depsfrom"/deps/*.o -pthread -lm -o "$d/certificate-probe" || return 1
}

run() { xarch_run "$2" "$3" "$B/$1/certificate-probe" "$PKITS" "$CERT/tests/data/certs" > "$B/$1/probe.out" 2> "$B/$1/probe.err"; }

status=0
fail() { echo "FAIL: $*"; status=1; }
same_as_host() { cmp -s <(grep -v '^sizeof' "$B/x86_64-linux-gnu/probe.out") <(grep -v '^sizeof' "$B/$1/probe.out"); }

echo "== machinery"
echo "   compilers: host $(gcc -dumpfullversion), cross $(aarch64-linux-gnu-gcc -dumpfullversion)"
build_deps aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 && build aarch64-linux-gnu aarch64-linux-gnu-gcc ||
  { echo "FAIL: cannot build for aarch64"; exit 1; }
elf=$(file -b "$B/aarch64-linux-gnu/certificate-probe")
case "$elf" in *aarch64*) echo "   ELF: $(echo "$elf" | cut -c1-70)" ;; *) fail "not an aarch64 binary: $elf" ;; esac
if "$B/aarch64-linux-gnu/certificate-probe" "$PKITS" "$CERT/tests/data/certs" > /dev/null 2>&1; then
  fail "the aarch64 binary ran without qemu"
else
  echo "   the aarch64 binary does not run natively (as it must not)"
fi
[ $status -eq 0 ] || exit 1

echo
echo "== the host (the control)"
build_deps x86_64-linux-gnu gcc && build x86_64-linux-gnu gcc || { echo "FAIL: cannot build for x86_64"; exit 1; }
run x86_64-linux-gnu x86_64-linux-gnu "" || { fail "the host's run failed"; tail -3 "$B/x86_64-linux-gnu/probe.err"; exit 1; }
H=$B/x86_64-linux-gnu/probe.out
echo "   $(tail -1 "$H")"
echo "   lines: parse $(grep -c '^parse ' "$H"), names $(grep -c '^names ' "$H"), chains $(grep -c '^chain ' "$H")"
# The probe measured what it says: every PKITS certificate, both verdicts, and
# policy sets that are not empty.
[ "$(grep -c '^parse ' "$H")" -ge 400 ] || fail "fewer than 400 certificates parsed on the host"
[ "$(grep -c '^chain .* rc=0 ' "$H")" -ge 100 ] || fail "fewer than 100 chains accepted on the host"
[ "$(grep -c '^chain ' "$H")" -gt "$(grep -c '^chain .* rc=0 ' "$H")" ] || fail "no chain refused on the host"
grep -q ' policy=' "$H" || fail "no policy set printed on the host"
grep -q ' eku=' "$H" || fail "no extendedKeyUsage walked on the host"

one() {
  local triple="$1" cc="$2" qemu="$3" desc="$4"
  [ "$triple" = x86_64-linux-gnu ] && return
  printf "\n== %s (%s)\n" "$triple" "$desc"
  if [ "$triple" != aarch64-linux-gnu ]; then
    build_deps "$triple" "$cc" "$qemu" && build "$triple" "$cc" || { fail "$triple: cannot build"; return 1; }
  fi
  run "$triple" "$triple" "$qemu" || { fail "$triple: the run failed"; head -3 "$B/$triple/probe.err"; return 1; }
  if same_as_host "$triple"; then
    echo "   $(wc -l < "$B/$triple/probe.out") lines, identical to the host's; $(grep '^sizeof' "$B/$triple/probe.out")"
  else
    fail "$triple: the output differs from the host's"
    diff <(grep -v '^sizeof' "$H") <(grep -v '^sizeof' "$B/$triple/probe.out") | head -6
  fi
}
xarch_each one || status=1

plant() {          # NAME LABEL FILE ANCHOR REPLACEMENT
  local name=$1 label=$2 file=$3 anchor=$4 repl=$5 P=$B/$1-src
  rm -rf "$P"; mkdir -p "$P"; cp -a "$CERT/." "$P/"
  # The image has no python: count and replace with bash, on the whole file.
  local text rest
  text=$(cat "$P/$file"; echo x); text=${text%x}
  rest=${text//"$anchor"/}
  [ $(( (${#text} - ${#rest}) / ${#anchor} )) -eq 1 ] ||
    { fail "$label: the anchor is not in $file exactly once"; return; }
  printf '%s' "${text/"$anchor"/"$repl"}" > "$P/$file"
  cmp -s "$P/$file" "$CERT/$file" && { fail "$label: the planted copy equals the original"; return; }
  if ! build "$name" aarch64-linux-gnu-gcc "$P" aarch64-linux-gnu; then
    fail "$label: the planted build does not compile"
  elif ! run "$name" aarch64-linux-gnu qemu-aarch64; then
    echo "   caught: the planted probe failed to run ($label)"
  elif same_as_host "$name"; then
    fail "$label: NOT CAUGHT, the planted output equals the host's"
  else
    echo "   caught ($label): $(diff <(grep -v '^sizeof' "$H") <(grep -v '^sizeof' "$B/$name/probe.out") | grep -c '^>') lines differ from the host's"
  fi
}
echo
echo "== the controls, each on aarch64: the output must differ from the host's"
plant p-fold "ASCII name values not case folded (RFC 4518)" src/names/dn.c \
  "    if (c >= 'A' && c <= 'Z') {
      c = c - 'A' + 'a';
    }
    a->started = 1;" "    a->started = 1;"
plant p-map "policyMappings ignored (RFC 5280 6.1.4 (b))" src/x509/policy.c \
  "if (!t.null && lv[i - 1u].map_n != 0) {" "if (0 && !t.null && lv[i - 1u].map_n != 0) {"
plant p-excl "excluded name-constraint subtrees ignored" src/x509/constraints.c \
  "  r = within_any(excluded, name, 1, &any);
  if (r == GCERT_OK) {
    return GCERT_ERR_MISMATCH;" "  r = within_any(excluded, name, 1, &any);
  if (r == GCERT_OK) {
    return GCERT_OK;"
plant p-eku "extendedKeyUsage walk skips its first purpose" src/x509/x509.c \
  "  result = gcert_der_next(&p, &left, &v);
  if (result != GCERT_OK || gcert_der_oid_ok(&v) != GCERT_OK) {
    return GCERT_ERR_CORRUPT;
  }
  *oid = v.value;" "  if (*cursor == 0) {
    (void)gcert_der_next(&p, &left, &v);
    if (left == 0) {
      return GCERT_ERR_FORMAT;
    }
  }
  result = gcert_der_next(&p, &left, &v);
  if (result != GCERT_OK || gcert_der_oid_ok(&v) != GCERT_OK) {
    return GCERT_ERR_CORRUPT;
  }
  *oid = v.value;"

echo
[ $status -eq 0 ] && echo "PASS: every target matches the host, and every plant is caught" || echo "FAIL"
exit $status

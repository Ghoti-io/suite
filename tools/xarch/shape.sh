#!/bin/bash
#
# The shape family's cross-target gates (CAP-12; AD-2, AD-17 of the shape-family
# architecture): the ones that need a cross compiler, and so cannot run inside
# a library's own `make test`.  Run it in the ghoti-xarch image, from the
# workspace root:
#
#   make -s -j1 -C libs/math prepare-corpora
#   podman run --rm -v "$PWD:/work:ro,z" ghoti-xarch:sid-gcc16 \
#     bash /work/suite/tools/xarch/shape.sh
#
# The first line is on the host: math's generated corpora are gitignored, the
# container has no Python and mounts the tree read-only.
#
# Ten sections, each of which shows its gate failing:
#
#   1. The copies of each gate script (math, shape-geometry, shape-scene,
#      shape-cpu, vector, shape-dxf) are byte-identical, because CONVENTIONS reuses one script text
#      per library; a copy that has drifted is named.  Planted: a changed copy, in shape-cpu, in vector and in shape-dxf.
#
#   2. The cross-target hash gate.  shape-hash-probe.c, built with
#      -ffp-contract=off and xarch_fp_cflags, must print the x86_64 hash on
#      every target in targets.sh (x86-64 as the reference, i686 with SSE, arm64,
#      and the big-endian s390x, powerpc, powerpc64 and sparc64).  Windows is
#      suite/tools/xwin/shape.sh.  Controls: i686 without the flags, and
#      aarch64 with contraction on, must print other hashes, which is what
#      shows the probe can see what the flags prevent.  Planted: one differing
#      bit on each target in turn; the gate must fail and name that target.
#
#   3. The no-x87 gate over the i686 build of each library's sources.  The gate
#      refuses x87 arithmetic and the rest, and allows the loads and stores the
#      i386 ABI needs to return a double in st(0) (see check-no-x87.sh), so a
#      control shows a double-returning function built with SSE, which does hold
#      an fld, passing.  Planted: the fixture built without the SSE flags has
#      x87 arithmetic and must be refused, and a hand-written faddp must be; an
#      arm64 object must be named as not x86 and refused when --require-x86
#      is given.
#
#      Math's native `long double` is x87 on i686 by definition, so the objects built from
#      libs/math/src/elementary/long_double_*.c legitimately hold fldt and friends; math's own gate for them
#      is tools/check-long-double-abi.py (make check-no-x87 in libs/math), which needs Python and the
#      container has none.  Those objects, and only those, are left out of the scan of math, by name,
#      and the output lists them.  Controls: the excluded set is not empty and each name is a source
#      file that exists, so it can neither silently grow nor go stale; planted: an x87 instruction in a
#      math object that is not a long_double_* file is still refused, while the same object named
#      long_double_* is the excluded kind.  Every other library is scanned in full.
#
#   4. The math corpus hash gate (CAP-1, AD-17).  libs/math/tools/corpus-hash.c,
#      built with every libs/math/src/elementary/*.c (sin, cos, tan, atan2, exp,
#      log, pow, hypot, sqrt, floor, ceil, trunc, round, rint, fabs, copysign,
#      scalbn, frexp and ilogb) and src/decimal/*.c (the probe also prints the
#      decimal conversions' hashes, outside the total) for each target (same flags,
#      xarch_fp_cflags), reads libs/math/tests/corpus and must print the hash
#      committed in libs/math/tests/corpus/trig.hash on every target.  The
#      controls are the same two (i686 without SSE, aarch64 with contraction
#      on) and so is the plant (one differing bit on each target in turn).
#      Story 4a (AD-17, AD-22): gmath_sqrt has two variants, the target's
#      instruction and the portable method, and every variant must be
#      bit-identical, so the probe is built twice for every target, as it is
#      (the instruction, where the target has one; the probe says whether it did)
#      and with -DGMATH_SQRT_PORTABLE, and both must print the committed hash;
#      the probe itself also runs both variants over the corpus and exits 1 when
#      they differ.  The plant is run on the portable build as well.
#
#   5. The libm gate on every target (AD-22): the sources of each library are
#      built for each target of the matrix at -O0, -O2 and -Os, and
#      check-libm.sh (which refuses every libm symbol) reads the objects with the
#      target's own nm: a compiler that turns a builtin into a call on one target
#      only is seen.  A fixture calling __builtin_sin on each target must be
#      refused, naming sin.
#
#      Math's exp_log_fused.c and trig_fused.c hold the copies compiled for x86-64's fused
#      multiply-add and are empty on every other target, and check-libm.sh refuses an object with no
#      symbols.  So on those targets these two objects, by name, are left out of its list and must
#      have no symbol at all; on x86-64 they are read with the rest.  Planted on each target: one of
#      them with a symbol, and an empty object under another name, are refused.
#
#   6. The shape-geometry hash gate (CAP-2, CAP-13, AD-17).  libs/shape-geometry/
#      tools/corpus-hash.c, built with every src/*/*.c of the library and the
#      cutil allocator stand-in in shape-stubs, must print the hash committed in
#      libs/shape-geometry/tests/corpus/geometry.hash on every target.  It
#      evaluates and bounds 3,000 curves of every kind in 2D and 3D, builds 80
#      paths and hashes it all in the library's own hash spelling, so a fused
#      multiply-add, x87 excess precision or a byte-order slip shows.  The
#      controls and the plant are the same as in section 4.  The stand-in
#      header must declare what cutil's does (checked here).
#
#   7. The shape-cpu hash gate (CAP-6, CAP-13, AD-17).  libs/shape-cpu/tools/
#      corpus-hash.c, built with every src/*/*.c of shape-cpu, of shape-scene,
#      of shape-geometry (the flattener and the device path it fills) and of
#      math, and cutil's real allocator.c and atomic.c, color's sources and
#      image's raster.c (the sink renders through shape-scene's contract into an
#      image raster, story 13b), must print the hashes committed in
#      libs/shape-cpu/tests/corpus/coverage.hash, render.hash, (strokes story S4c) dense.hash, render-fast.hash and the filter scenes'
#      filter.hash and filter-fast.hash (every primitive of the filter engine, both color spaces, maps that turn, shear and mirror, backdrop
#      filters: libs/shape-cpu/tests/filter_fixtures.h) on every target.
#      The coverage part fills random polygons under both fill rules, random
#      curves, rectangles with an open subpath, and shapes moved to the corners
#      of the 26.6 range, and hashes every coverage in the library's own
#      spelling, so a byte-order slip, a 32-bit size assumption or a
#      host-dependent division shows.  The render part draws the fixture set of
#      tests/render_fixtures.h (since story 14a with runs from a font, drawn by
#      both routes through shape-scene's test glyph provider) on the four
#      formats the sink writes and prints
#      each render's hash (the goldens) and their fold.  Controls: a probe that
#      folds its results in the host's byte order must print the committed
#      hashes on a little-endian target and others on a big-endian one; and,
#      because the compositor is double arithmetic, i686 without the SSE flags
#      and aarch64 with contraction on must print another render hash, and
#      another hash of the filter scenes on each tier (the filter engine is
#      the same arithmetic, with math's exp, pow, sqrt, sin and cos).  The
#      plant (one differing bit on each target in turn) is as in section 4,
#      and the one planted build must also move each part's own value.
#
#   8. The shape-scene hash gate (CAP-13, CAP-16, AD-17).  libs/shape-scene/tools/
#      corpus-hash.c, built with every src/*/*.c of shape-scene, of shape-geometry
#      and of math, and the cutil allocator stand-in, must print the hash
#      committed in libs/shape-scene/tests/corpus/scene.hash on every target.  It
#      interns 64 random paths (each twice), 24 glyph runs of both sources and
#      builds 40 lists of every kind of item, a third of them frozen into
#      pictures that later lists instance, and hashes every resource hash, list
#      hash, count, expansion and picture depth and the store's counters in
#      shape-geometry's spelling, and (story 13a) renders every list through the
#      test sink on a stream under a scale and on a raster, folding in the
#      results, the output and report hashes and the stamped pixels; and (story
#      14a) runs from faces of the test glyph provider: each route's decision,
#      the fast tier's device paths, the general route's maps and outlines, and
#      the check, on every target, that with hinting off the fast tier is the
#      general route under the snapped map (AD-5); and (strokes story S1) a
#      stroke section, printed as a hash and count of its own beside the first
#      pair (stroke styles read back canonical, SK10's bounds under composed
#      maps, strokes' notices and features, renders by sinks that draw, expand
#      or refuse them, a retained scene's diff of stroke nodes), a plane section
#      (color-paint story P4) and a placeholder section, each a pair of its own (and,
#      since masks-images-patterns stories I1, I2 and M1, an image, an image-paint and a mask
#      section): every pair of scene.hash is read and must be printed.  The maps
#      are the composition of two general maps with entries over 1000, so their
#      entries are sums of two products of inexact doubles:
#      the two controls of section 4 (i686 without SSE, aarch64 with contraction
#      on) apply, and so does the plant (one differing bit on each target in
#      turn).  The library uses cutil's mutex and atomic counts, so this probe (and
#      the section 3 and 5 builds of the scene's sources) is built against cutil's
#      real headers, generated libver_gen.h, allocator.c and atomic.c, never the
#      stand-in.
#
#   9. The font provider's hash gate (story 14b; AD-1, AD-5, CAP-10).  libs/font/
#      tools/scene-hash.c, built with every source of font, shape-cpu,
#      shape-scene, shape-geometry and math and the parts of cutil, color and
#      image section 7 uses (font's other dependencies are never reached and are
#      stubbed), must print the hash committed in libs/font/tests/data/golden/
#      scene.hash on every target (the pair of the renders and, strokes story S5, the
#      pair of the stroked text, with every `fixture` and `stroke-fixture` line), and
#      exits 1 if AD-5's or AD-1's equality fails there.  Control: the probe folding in the host's byte order prints the
#      committed hash on a little-endian target and another on a big-endian one.
#      The plant (one differing bit on each target in turn) is as in section 4.
#
#  10. The success scene (story 16; the SPEC's success signal, CAP-11, CAP-12).
#      libs/font/examples/font-scene.c, built as section 9 builds its probe, draws
#      one retained scene (a star under both fill rules, a group of opacity 0.6
#      under a clip, a glyph on the hinted fast tier and a turned one on the
#      general route, from the pinned real font DejaVu Sans 2.37) through
#      shape-cpu and the test sink, publishes a driver's edit and redraws its
#      damage; everything it prints must be suite/tools/shape-success/
#      expected.txt on every target.  The font is fetched by suite/tools/
#      shape-success/fetch.sh (SUCCESS_FONT names another copy) and its digest is
#      checked; a missing font fails the section.  Control: i686 without the SSE
#      flags must print something else.  The default text (AB) does not: its output is
#      the same under x87 (no input of that scene lands near a rounding boundary), so
#      the control runs the scene with glyph pairs that do (SENS_TEXTS: the turned
#      glyph's outline in the test sink's stream differs in its last digits), which
#      every target must also print as x86_64 does (a2, with its own plant, c2).  aarch64 with contraction on prints this scene's
#      output unchanged (story 16's first run: its few fused products move no
#      8-bit pixel), so it is no control here; section 7's renders are.  The
#      plant (one differing bit on each target in turn) is as in section 4.
#
# Arm64 is run under qemu-user, not on an arm64 machine; real arm64 hardware
# runs suite/tools/shape-success/check.sh.  A target that cannot be built or run fails the
# section, naming it.
#
# Sources of the libraries that follow a scaffold may include their
# dependencies' headers: put the -I flags in SHAPE_DEP_INCLUDES.
#
# Exit status 0 only if every section holds.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
. "$HERE/targets.sh"
# Dependencies' headers for the libraries' sources: cutil's allocator is a stand-in
# (shape-stubs), checked against the real header in section 6.
# math's headers (shape-geometry's rotations call gmath_sin and gmath_cos) are the library's
# own, with the generated header section 3 writes into $B/gen/math (math is the first of LIBS).

B=${B:-/tmp/xarch-shape}
SHAPE_DEP_INCLUDES=${SHAPE_DEP_INCLUDES--I$HERE/shape-stubs -I$ROOT/libs/math/include -I$B/gen/math/generated -I$ROOT/libs/shape-geometry/include -I$B/gen/shape-geometry/generated}
# shape-scene uses cutil's mutex and atomic counts (Corey, 2026-10-19: cutil is the suite's cross-platform layer), so its
# sources are built against cutil's real headers, with the generated header that section 3 writes into $B/gen/cutil, and its
# probe links cutil's atomic.c and allocator.c.  The other libraries keep the allocator stand-in (shape-stubs): the two must
# not meet in one translation unit, because the real headers rename the stand-in's names.
# shape-scene also names `color`'s types (a color description, the gamut names) and calls gcol_gamut_identify (Corey's story 12),
# so its sources see color's headers, with the generated header written into $B/gen/color, and the probe is linked with
# What the probes reach of security: color's profile code digests with MD5, font keys a scene's face by SHA-256, and both
# wipe what they leave with secret.c and core's clears.
SECURITY_SOURCES=""
for f in md5/md5 sha256/sha256 secret/secret core/stack_clear core/registers core/registers_x86 core/registers_a64; do
  SECURITY_SOURCES="$SECURITY_SOURCES $ROOT/libs/security/src/$f.c"
done
# color's sources: the sink names color's gamuts, and image's description check reads with color.
# Since story 13a a sink's target names `image`'s raster and the test sink stamps one, so the scene's sources see image's
# headers (generated header in $B/gen/image) and the probe is linked with image's raster.c and what it calls.
SCENE_DEP_INCLUDES="-I$ROOT/libs/cutil/include -I$B/gen/cutil/include -I$ROOT/libs/color/include -I$B/gen/color/generated -I$ROOT/libs/security/include -I$B/gen/security/generated -I$ROOT/libs/image/include -I$B/gen/image/generated -I$ROOT/libs/math/include -I$B/gen/math/generated -I$ROOT/libs/shape-geometry/include -I$B/gen/shape-geometry/generated"
# shape-cpu's sink (story 13b) includes shape-scene's contract and with it everything the scene's sources see.
CPU_DEP_INCLUDES="$SCENE_DEP_INCLUDES -I$ROOT/libs/shape-scene/include -I$B/gen/shape-scene/generated"
dep_includes() {
  case "$1" in
    shape-scene) echo "$SCENE_DEP_INCLUDES" ;;
    shape-cpu) echo "$CPU_DEP_INCLUDES" ;;
    *) echo "${SHAPE_DEP_INCLUDES:-}" ;;
  esac
}
case "$B" in
  ""|/|/tmp|/tmp/|/work|/work/*|"$HOME"|"$HOME"/)
    echo "shape.sh: refusing B='$B' (it is deleted and recreated)" >&2; exit 2 ;;
esac
case "$B" in /*) ;; *) echo "shape.sh: B must be absolute, got '$B'" >&2; exit 2 ;; esac
rm -rf "$B"; mkdir -p "$B"
make -s -C "$ROOT/libs/cutil" BUILD_DIR="$B/gen/cutil" "$B/gen/cutil/include/ghoti.io/cutil/libver_gen.h" > "$B/gen-cutil.log" 2>&1 \
  || { echo "shape.sh: could not write cutil's libver_gen.h (see $B/gen-cutil.log)" >&2; exit 2; }
# cutil's other generated header names the types of 4 and 8 bytes, which are these on every target here.
sed 's/FLOAT32/float/; s/FLOAT64/double/' "$ROOT/libs/cutil/src/float.h.template" > "$B/gen/cutil/include/ghoti.io/cutil/float.h" \
  || { echo "shape.sh: could not write cutil's float.h" >&2; exit 2; }
make -s -C "$ROOT/libs/color" SKIP_DEP_CHECK=1 BUILD_DIR="$B/gen/color" "$B/gen/color/generated/ghoti.io/color/libver_gen.h" > "$B/gen-color.log" 2>&1 \
  || { echo "shape.sh: could not write color's libver_gen.h (see $B/gen-color.log)" >&2; exit 2; }
# color's profile code digests with security's MD5, which wipes its state with secret.c.
make -s -C "$ROOT/libs/security" SKIP_DEP_CHECK=1 BUILD_DIR="$B/gen/security" "$B/gen/security/generated/ghoti.io/security/libver_gen.h" > "$B/gen-security.log" 2>&1 \
  || { echo "shape.sh: could not write security's libver_gen.h (see $B/gen-security.log)" >&2; exit 2; }
make -s -C "$ROOT/libs/image" SKIP_DEP_CHECK=1 BUILD_DIR="$B/gen/image" "$B/gen/image/generated/ghoti.io/image/libver_gen.h" > "$B/gen-image.log" 2>&1 \
  || { echo "shape.sh: could not write image's libver_gen.h (see $B/gen-image.log)" >&2; exit 2; }

LIBS="math shape-geometry shape-scene shape-cpu"
# Section 1 only: vector, shape-dxf, font, layout-inline and layout carry the same gate scripts but are not built by the other sections.
SYNC_LIBS="$LIBS vector shape-dxf font layout-inline layout"
status=0

#---------------------------------------------------------------------------
echo "1. the copies of each gate script are identical"
SCRIPTS="check-edges.sh check-libm.sh check-no-x87.sh check-gates.sh check-fp-contract.sh check-stamps.py run-examples.sh"
# same_text REFERENCE FILE... -> 0 if every file equals REFERENCE; names a differing one.
same_text() {
  local ref=$1 f rc=0
  shift
  for f in "$@"; do
    if ! cmp -s "$ref" "$f"; then
      echo "   differs: $f"
      rc=1
    fi
  done
  return $rc
}
sync_gate() {
  local rc=0 s l files
  for s in $SCRIPTS; do
    files=""
    for l in $SYNC_LIBS; do
      # font's examples are command-line tools that take a font file, so it has no run-examples.sh to run them with;
      # layout-inline and layout run theirs through their own Makefile's examples target.
      case "$l:$s" in font:run-examples.sh|layout-inline:run-examples.sh|layout:run-examples.sh) continue ;; esac
      files="$files $1/$l/tools/$s"
      [ -f "$1/$l/tools/$s" ] || { echo "   missing: $1/$l/tools/$s"; rc=1; }
    done
    # shellcheck disable=SC2086
    same_text "$1/math/tools/$s" $files || rc=1
  done
  return $rc
}
# The plant works on a copy of the tools directories, so the real ones are
# never touched.
mkdir -p "$B/sync"
for l in $SYNC_LIBS; do mkdir -p "$B/sync/$l"; cp -r "$ROOT/libs/$l/tools" "$B/sync/$l/"; done
if sync_gate "$ROOT/libs" > "$B/sync-real.txt" 2>&1; then
  echo "   ok    every script is the same text in $(echo $SYNC_LIBS | wc -w) libraries"
else
  sed 's/^/   | /' "$B/sync-real.txt"
  echo "   FAIL  the gate scripts have drifted"
  status=1
fi
echo "# drift" >> "$B/sync/shape-cpu/tools/check-libm.sh"
if sync_gate "$B/sync" > "$B/sync-plant.txt" 2>&1; then
  echo "   FAIL  planted drift in shape-cpu/check-libm.sh was not caught"
  status=1
elif grep -q "sync/shape-cpu/tools/check-libm.sh" "$B/sync-plant.txt"; then
  echo "   ok    planted drift is caught, naming the file"
else
  cat "$B/sync-plant.txt"
  echo "   FAIL  the planted drift failed the gate without naming the file"
  status=1
fi
# vector's copy is read too: a drifted copy there is named.
cp "$ROOT/libs/math/tools/check-libm.sh" "$B/sync/shape-cpu/tools/check-libm.sh"
echo "# drift" >> "$B/sync/vector/tools/check-libm.sh"
if sync_gate "$B/sync" > "$B/sync-plant-vector.txt" 2>&1; then
  echo "   FAIL  planted drift in vector/check-libm.sh was not caught"
  status=1
elif grep -q "sync/vector/tools/check-libm.sh" "$B/sync-plant-vector.txt"; then
  echo "   ok    planted drift in vector is caught, naming the file"
else
  cat "$B/sync-plant-vector.txt"
  echo "   FAIL  the planted drift in vector failed the gate without naming the file"
  status=1
fi
# shape-dxf's copy is read too.
cp "$ROOT/libs/math/tools/check-libm.sh" "$B/sync/vector/tools/check-libm.sh"
echo "# drift" >> "$B/sync/shape-dxf/tools/check-libm.sh"
if sync_gate "$B/sync" > "$B/sync-plant-dxf.txt" 2>&1; then
  echo "   FAIL  planted drift in shape-dxf/check-libm.sh was not caught"
  status=1
elif grep -q "sync/shape-dxf/tools/check-libm.sh" "$B/sync-plant-dxf.txt"; then
  echo "   ok    planted drift in shape-dxf is caught, naming the file"
else
  cat "$B/sync-plant-dxf.txt"
  echo "   FAIL  the planted drift in shape-dxf failed the gate without naming the file"
  status=1
fi
# layout-inline's and layout's copies are read too.
cp "$ROOT/libs/math/tools/check-libm.sh" "$B/sync/shape-dxf/tools/check-libm.sh"
for drifted in layout-inline layout; do
  echo "# drift" >> "$B/sync/$drifted/tools/check-libm.sh"
  if sync_gate "$B/sync" > "$B/sync-plant-$drifted.txt" 2>&1; then
    echo "   FAIL  planted drift in $drifted/check-libm.sh was not caught"
    status=1
  elif grep -q "sync/$drifted/tools/check-libm.sh" "$B/sync-plant-$drifted.txt"; then
    echo "   ok    planted drift in $drifted is caught, naming the file"
  else
    cat "$B/sync-plant-$drifted.txt"
    echo "   FAIL  the planted drift in $drifted failed the gate without naming the file"
    status=1
  fi
  cp "$ROOT/libs/math/tools/check-libm.sh" "$B/sync/$drifted/tools/check-libm.sh"
done

#---------------------------------------------------------------------------
echo
echo "2. the cross-target hash gate"
FP="-O2 -std=gnu17 -Wall -Wextra -Werror -ffp-contract=off"

# build_run TRIPLE CC QEMU TAG FLAGS... -> prints the hash; binary in $B/TAG-TRIPLE
build_run() {
  local triple=$1 cc=$2 qemu=$3 tag=$4
  shift 4
  "$cc" "$@" "$HERE/shape-hash-probe.c" -o "$B/$tag-$triple" -lm 2> "$B/$tag-$triple.err" || return 1
  xarch_run "$triple" "$qemu" "$B/$tag-$triple" > "$B/$tag-$triple.txt" 2>> "$B/$tag-$triple.err" || return 1
  awk '/^shape.hash/{print $2}' "$B/$tag-$triple.txt"
}

declare -A OK PLANT
reference=""
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  OK[$triple]=$(build_run "$triple" "$cc" "$qemu" ok $FP $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the probe (see $B/ok-$triple.err)"; status=1; OK[$triple]=""; }
  # shellcheck disable=SC2046
  PLANT[$triple]=$(build_run "$triple" "$cc" "$qemu" plant $FP -DSHAPE_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted probe"; status=1; PLANT[$triple]=""; }
done <<EOT
$XARCH_TARGETS
EOT
reference=${OK[x86_64-linux-gnu]:-}
[ -n "$reference" ] || { echo "   FAIL  no x86_64 reference hash"; status=1; }

# hash_gate PLANTED_TRIPLE -> 0 if every target's hash is the reference's.  The
# planted target contributes the hash of its planted build.
hash_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${PLANT[$triple]:-}; else got=${OK[$triple]:-}; fi
    if [ -n "$got" ] && [ "$got" = "$reference" ]; then
      printf "   ok    %-22s %s\n" "$triple" "$got"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "${got:-none}" "$reference"
      rc=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT
  return $rc
}

echo " a. every target agrees with x86_64"
hash_gate "" || status=1

echo " b. the controls: the probe sees what the flags prevent"
# i686 without the SSE flags: excess precision.
bare=$(build_run i686-linux-gnu i686-linux-gnu-gcc qemu-i386 bare $FP) || bare=""
if [ -n "$bare" ] && [ "$bare" != "$reference" ]; then
  echo "   ok    i686 without -msse2 -mfpmath=sse prints $bare, not $reference"
else
  echo "   FAIL  i686 without the SSE flags printed '${bare:-nothing}': the probe cannot see x87"
  status=1
fi
# aarch64 with contraction on: a fused multiply-add.
fused=$(build_run aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 fused -O2 -std=gnu17 -ffp-contract=fast) || fused=""
if [ -n "$fused" ] && [ "$fused" != "$reference" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints $fused, not $reference"
else
  echo "   FAIL  aarch64 with contraction on printed '${fused:-nothing}': the probe cannot see a fused multiply-add"
  status=1
fi

echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if hash_gate "$triple" > "$B/planted-$triple.txt" 2>&1; then
    echo "   FAIL  the gate passed with a bit flipped on $triple: it checks nothing there"
    status=1
  elif grep -q "FAIL  $triple " "$B/planted-$triple.txt" \
    && [ "$(grep -c FAIL "$B/planted-$triple.txt")" -eq 1 ]; then
    echo "   ok    $triple: caught, and only $triple named"
  else
    sed 's/^/   | /' "$B/planted-$triple.txt"
    echo "   FAIL  the gate failed, but not on $triple alone"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "3. no x87 instruction in the i686 build"
I686="i686-linux-gnu-gcc"
export OBJDUMP=i686-linux-gnu-objdump
SSE=$(xarch_fp_cflags i686-linux-gnu)
GATE="$ROOT/libs/math/tools/check-no-x87.sh"

# Math's native long double is x87 on i686 by definition: the objects of src/elementary/long_double_*.c are the one set
# this section does not scan (math's own gate, tools/check-long-double-abi.py, covers them on a host with Python).
math_x87_native() {
  case "$(basename "$1")" in elementary_long_double_*.c.o) return 0 ;; esac
  return 1
}

for l in $LIBS; do
  g="$B/gen/$l"
  mkdir -p "$g" "$B/obj/$l"
  if ! make -s -C "$ROOT/libs/$l" libver-gen BUILD_DIR="$g" > "$B/gen-$l.log" 2>&1; then
    echo "   FAIL  $l: could not write libver_gen.h (see $B/gen-$l.log)"
    status=1
    continue
  fi
  objs=""
  ok=1
  while IFS= read -r src; do
    o="$B/obj/$l/$(echo "${src#"$ROOT/libs/$l/src/"}" | tr / _).o"
    # shellcheck disable=SC2086
    if ! $I686 -std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off $SSE \
      -fPIC -fvisibility=hidden -I"$ROOT/libs/$l/include" -I"$g/generated" $(dep_includes "$l") \
      -c "$src" -o "$o" 2> "$o.err"; then
      echo "   FAIL  $l: cannot build $src for i686 (see $o.err)"
      ok=0; status=1
    fi
    objs="$objs $o"
  done < <(find "$ROOT/libs/$l/src" -name '*.c' | sort)
  [ "$ok" -eq 1 ] || continue
  if [ "$l" = math ]; then
    scan=""; skipped=""
    for o in $objs; do
      if math_x87_native "$o"; then skipped="$skipped $(basename "$o")"; else scan="$scan $o"; fi
    done
    if [ -z "$skipped" ]; then
      echo "   FAIL  math: no object of src/elementary/long_double_*.c, so the excluded set is empty (the exclusion is stale)"
      status=1
    fi
    for n in $skipped; do
      n=${n%.o}
      if [ ! -f "$ROOT/libs/math/src/elementary/${n#elementary_}" ]; then
        echo "   FAIL  math: excluded $n names no source file libs/math/src/elementary/${n#elementary_}"
        status=1
      fi
    done
    echo "   note  math: left out of the x87 scan, by name (native long double is x87 on i686 by definition; math's own gate, check-long-double-abi.py, covers them):$(echo "$skipped" | sed 's/\.c\.o//g')"
    objs="$scan"
  fi
  # shellcheck disable=SC2086
  if out=$("$ROOT/libs/$l/tools/check-no-x87.sh" --require-x86 $objs 2>&1); then
    echo "   ok    $l: $out"
  else
    echo "$out" | sed 's/^/   | /'
    echo "   FAIL  $l: an x87 instruction, or no i686 object"
    status=1
  fi
done

echo " controls and plants for the i686 gate"
# The probe with the SSE flags: clean.  Without: x87, and the gate must refuse it.
$I686 -std=gnu17 -O2 -ffp-contract=off $SSE -c "$HERE/shape-hash-probe.c" -o "$B/x87-sse.o" 2> "$B/x87-sse.err"
$I686 -std=gnu17 -O2 -ffp-contract=off -mfpmath=387 -c "$HERE/shape-hash-probe.c" -o "$B/x87-387.o" 2> "$B/x87-387.err"
printf 'void x87_asm(void) { __asm__ volatile("fld1\\n\\tfld1\\n\\tfaddp\\n\\tfstp %%%%st(0)" ::: "st", "st(1)"); }\n' > "$B/x87-asm.c"
$I686 -std=c17 -O2 -c "$B/x87-asm.c" -o "$B/x87-asm.o" 2> "$B/x87-asm.err"
# A function returning a double: the i386 ABI returns it in st(0), so even an SSE
# build holds a load of it, which the gate must allow (and shows the case is real).
printf 'double ret_double(double a, double b) { return a * b + a; }\n' > "$B/x87-ret.c"
$I686 -std=c17 -O2 -ffp-contract=off $SSE -c "$B/x87-ret.c" -o "$B/x87-ret.o" 2> "$B/x87-ret.err"
if i686-linux-gnu-objdump -d --no-show-raw-insn "$B/x87-ret.o" | grep -qE '\sfld[ls]?\s'; then
  echo "   ok    control: an SSE build of a double-returning function does hold an ABI fld"
else
  echo "   FAIL  control: the double-returning fixture holds no fld, so the ABI case is untested"
  status=1
fi
if out=$("$GATE" --require-x86 "$B/x87-ret.o" 2>&1); then
  echo "   ok    control: that ABI fld is allowed ($out)"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  control: a double-returning function built with SSE was refused"
  status=1
fi
if out=$("$GATE" --require-x86 "$B/x87-sse.o" 2>&1); then
  echo "   ok    control: the fixture built with -msse2 -mfpmath=sse passes ($out)"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  control: the SSE build of the fixture was refused"
  status=1
fi
if out=$("$GATE" --require-x86 "$B/x87-387.o" 2>&1); then
  echo "   FAIL  planted: the fixture built with -mfpmath=387 passed"
  status=1
elif echo "$out" | grep -q 'x87-387.o'; then
  echo "   ok    planted: the 387 build of the fixture is refused, naming the file"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  planted: the 387 build was refused without naming the file"
  status=1
fi
if out=$("$GATE" --require-x86 "$B/x87-asm.o" 2>&1); then
  echo "   FAIL  planted: a hand-written faddp passed"
  status=1
elif echo "$out" | grep -q 'faddp'; then
  echo "   ok    planted: a hand-written faddp is refused, naming the instruction"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  planted: faddp refused without naming the instruction"
  status=1
fi
# The exclusion of math's long_double_* objects is by name and no wider: an x87 instruction in any other math object is refused,
# and the same object under a long_double_* name is the excluded kind.
mkdir -p "$B/obj/plant"
cp "$B/x87-asm.o" "$B/obj/plant/elementary_plant_not_native.c.o"
cp "$B/x87-asm.o" "$B/obj/plant/elementary_long_double_plant.c.o"
if math_x87_native "$B/obj/plant/elementary_plant_not_native.c.o"; then
  echo "   FAIL  planted: an object that is not a long_double_* file was excluded"
  status=1
elif out=$("$GATE" --require-x86 "$B/obj/plant/elementary_plant_not_native.c.o" 2>&1); then
  echo "   FAIL  planted: an x87 instruction in a math object that is not a long_double_* file passed"
  status=1
elif echo "$out" | grep -q 'elementary_plant_not_native'; then
  echo "   ok    planted: an x87 instruction in a math object that is not a long_double_* file is refused, naming it"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  planted: the non-native math object was refused without being named"
  status=1
fi
if math_x87_native "$B/obj/plant/elementary_long_double_plant.c.o"; then
  echo "   ok    control: the same object under a long_double_* name is the excluded kind (the exclusion is by name)"
else
  echo "   FAIL  control: a long_double_* object name was not excluded"
  status=1
fi
# An arm64 object: not judged without the flag, refused with it.
aarch64-linux-gnu-gcc -std=gnu17 -O2 -c "$HERE/shape-hash-probe.c" -o "$B/arm.o" 2> "$B/arm.err"
if out=$(OBJDUMP=aarch64-linux-gnu-objdump "$GATE" "$B/arm.o" 2>&1) && echo "$out" | grep -q 'SKIPPED'; then
  echo "   ok    an arm64 object is named as not x86 and skipped, loudly"
else
  echo "$out" | sed 's/^/   | /'
  echo "   FAIL  an arm64 object was not reported as skipped"
  status=1
fi
if OBJDUMP=aarch64-linux-gnu-objdump "$GATE" --require-x86 "$B/arm.o" > "$B/arm-req.txt" 2>&1; then
  echo "   FAIL  --require-x86 passed an arm64 object"
  status=1
else
  echo "   ok    --require-x86 refuses a population with no x86 file"
fi

#---------------------------------------------------------------------------
echo
echo "4. the math corpus hash gate (libs/math: nineteen functions, sqrt in both variants)"
MATH="$ROOT/libs/math"
CORPUS="$MATH/tests/corpus"
mg="$B/gen/math-hash"
mkdir -p "$mg"
if ! make -s -C "$MATH" libver-gen BUILD_DIR="$mg" > "$B/gen-math-hash.log" 2>&1; then
  echo "   FAIL  math: could not write libver_gen.h (see $B/gen-math-hash.log)"
  status=1
fi
committed_hash=$(awk '$1=="hash"{print $2}' "$CORPUS/trig.hash")
committed_count=$(awk '$1=="count"{print $2}' "$CORPUS/trig.hash")
if [ -z "$committed_hash" ] || [ -z "$committed_count" ]; then
  echo "   FAIL  no committed hash in $CORPUS/trig.hash"
  status=1
fi
MFLAGS="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -DGMATH_BUILD -I$MATH/include -I$mg/generated"

# math's generated corpora are prepared on the host before this script runs (the container mounts the tree read-only
# and has no Python); a probe that cannot open one says so, and this names the step.
corpus_hint() {
  if grep -qs "cannot open" "$1.txt" "$1.err"; then
    echo "   hint  a generated corpus is missing: run 'make -s -j1 -C libs/math prepare-corpora' on the host first"
  fi
}

# Only this test client needs the platform fenv routines; math production remains libm-free.
# math_run TRIPLE CC QEMU TAG FLAGS... -> prints "HASH COUNT"; binary in $B/math-TAG-TRIPLE
math_run() {
  local triple=$1 cc=$2 qemu=$3 tag=$4 out
  shift 4
  "$cc" $MFLAGS "$@" "$MATH/tools/corpus-hash.c" "$MATH"/src/elementary/*.c "$MATH"/src/decimal/*.c \
    -o "$B/math-$tag-$triple" -lm 2> "$B/math-$tag-$triple.err" || return 1
  xarch_run "$triple" "$qemu" "$B/math-$tag-$triple" "$CORPUS" > "$B/math-$tag-$triple.txt" 2>> "$B/math-$tag-$triple.err" || return 1
  awk '/^math.trig.hash/{h=$2} /^math.trig.count/{c=$2} END{if (h != "") print h, c}' "$B/math-$tag-$triple.txt"
}

declare -A MOK MPLANT MPOK MPPLANT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  MOK[$triple]=$(math_run "$triple" "$cc" "$qemu" ok $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the math hash probe (see $B/math-ok-$triple.err)"; status=1; MOK[$triple]=""; }
  corpus_hint "$B/math-ok-$triple"
  # shellcheck disable=SC2046
  MPLANT[$triple]=$(math_run "$triple" "$cc" "$qemu" plant -DGMATH_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted math hash probe"; status=1; MPLANT[$triple]=""; }
  # shellcheck disable=SC2046
  MPOK[$triple]=$(math_run "$triple" "$cc" "$qemu" port -DGMATH_SQRT_PORTABLE $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the math hash probe with the portable square root (see $B/math-port-$triple.err)"; status=1; MPOK[$triple]=""; }
  # shellcheck disable=SC2046
  MPPLANT[$triple]=$(math_run "$triple" "$cc" "$qemu" portplant -DGMATH_SQRT_PORTABLE -DGMATH_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted portable math hash probe"; status=1; MPPLANT[$triple]=""; }
done <<EOT
$XARCH_TARGETS
EOT

# math_gate KIND PLANTED_TRIPLE -> 0 if every target prints the committed hash and count.  KIND is
# "default" or "port" (the build with -DGMATH_SQRT_PORTABLE).
math_gate() {
  local kind=$1 planted=$2 rc=0 triple cc qemu desc got hw
  local -n okarr=MOK plantarr=MPLANT
  if [ "$kind" = port ]; then
    local -n okarr=MPOK plantarr=MPPLANT
  fi
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${plantarr[$triple]:-}; else got=${okarr[$triple]:-}; fi
    hw=""
    if [ "$kind" = default ] && [ -f "$B/math-ok-$triple.txt" ]; then
      hw=$(awk '/^math.sqrt_hardware.available/{print ($2 == 1) ? "sqrt: instruction" : "sqrt: portable only"}' "$B/math-ok-$triple.txt")
    fi
    if [ -n "$got" ] && [ "$got" = "$committed_hash $committed_count" ]; then
      printf "   ok    %-22s %s  %s\n" "$triple" "$got" "$hw"
    else
      printf "   FAIL  %-22s %s  (want %s %s)\n" "$triple" "${got:-none}" "$committed_hash" "$committed_count"
      rc=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT
  return $rc
}

echo " a. every target prints the committed hash (the square root as the target has it)"
math_gate default "" || status=1

echo " a2. the same, built with -DGMATH_SQRT_PORTABLE: the portable square root is bit-identical on every target"
math_gate port "" || status=1

echo " b. the controls: the probe sees what the flags prevent"
mbare=$(math_run i686-linux-gnu i686-linux-gnu-gcc qemu-i386 bare) || mbare=""
if [ -n "$mbare" ] && [ "$mbare" != "$committed_hash $committed_count" ]; then
  echo "   ok    i686 without -msse2 -mfpmath=sse prints $mbare, not the committed hash"
else
  echo "   FAIL  i686 without the SSE flags printed '${mbare:-nothing}': the hash cannot see x87"
  status=1
fi
mfused=$(math_run aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 fused -ffp-contract=fast) || mfused=""
if [ -n "$mfused" ] && [ "$mfused" != "$committed_hash $committed_count" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints $mfused, not the committed hash"
else
  echo "   FAIL  aarch64 with contraction on printed '${mfused:-nothing}': the hash cannot see a fused multiply-add"
  status=1
fi

for kind in default port; do
  echo " c. planted ($kind build): one differing bit on each target in turn must fail the gate, naming it"
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if math_gate "$kind" "$triple" > "$B/math-planted-$kind-$triple.txt" 2>&1; then
      echo "   FAIL  the math gate passed with a bit flipped on $triple: it checks nothing there"
      status=1
    elif grep -q "FAIL  $triple " "$B/math-planted-$kind-$triple.txt" \
      && [ "$(grep -c FAIL "$B/math-planted-$kind-$triple.txt")" -eq 1 ]; then
      echo "   ok    $triple: caught, and only $triple named"
    else
      sed 's/^/   | /' "$B/math-planted-$kind-$triple.txt"
      echo "   FAIL  the math gate failed, but not on $triple alone"
      status=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT
done

echo " d. the variants: the probe runs both square roots and ldexp over the corpus on every target"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if [ -f "$B/math-ok-$triple.txt" ] && grep -q '^math.sqrt_hardware.hash' "$B/math-ok-$triple.txt" \
    && [ "$(awk '$1=="math.sqrt.hash"{print $2}' "$B/math-ok-$triple.txt")" = "$(awk '$1=="math.sqrt_portable.hash"{print $2}' "$B/math-ok-$triple.txt")" ] \
    && [ "$(awk '$1=="math.sqrt.hash"{print $2}' "$B/math-ok-$triple.txt")" = "$(awk '$1=="math.sqrt_hardware.hash"{print $2}' "$B/math-ok-$triple.txt")" ] \
    && [ "$(awk '$1=="math.scalbn.hash"{print $2}' "$B/math-ok-$triple.txt")" = "$(awk '$1=="math.ldexp.hash"{print $2}' "$B/math-ok-$triple.txt")" ]; then
    printf "   ok    %-22s sqrt = sqrt_portable = sqrt_hardware, scalbn = ldexp  (%s)\n" "$triple" \
      "$(awk '/^math.sqrt_hardware.available/{print ($2 == 1) ? "instruction used" : "no instruction: portable twice"}' "$B/math-ok-$triple.txt")"
  else
    echo "   FAIL  $triple: the variants do not agree, or the probe did not report them"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

echo " e. planted: one differing bit in the hardware square root alone must make the probe report the variant"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  if math_run "$triple" "$cc" "$qemu" varplant -DGMATH_PLANT_VARIANT $(xarch_fp_cflags "$triple") > /dev/null 2>&1; then
    echo "   FAIL  $triple: the probe passed with the hardware square root one bit off"
    status=1
  elif grep -q '^math.variants.mismatch  sqrt_hardware' "$B/math-varplant-$triple.txt"; then
    echo "   ok    $triple: the variant mismatch is reported, naming sqrt_hardware"
  else
    echo "   FAIL  $triple: the probe failed, but without naming the variant"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "5. no libm symbol in any library's objects, on every target (AD-22)"
GATEL="$ROOT/libs/math/tools/check-libm.sh"
nm_of() {
  case "$1" in
    x86_64-linux-gnu) echo nm ;;
    *) echo "$1-nm" ;;
  esac
}
# Math's copies for x86-64's fused multiply-add: empty objects on every other target.
MATH_FUSED="exp_log_fused.c trig_fused.c"
# math_fused_empty TRIPLE OBJECT -> 0 if OBJECT is one of them and TRIPLE is a target where it is meant to be empty.
math_fused_empty() {
  local n
  [ "$1" = x86_64-linux-gnu ] && return 1
  for n in $MATH_FUSED; do
    [ "$(basename "$2")" = "elementary_$n.o" ] && return 0
  done
  return 1
}
# no_symbols NM OBJECT -> 0 if NM can read OBJECT and finds nothing in it; says what is wrong otherwise.
no_symbols() {
  local syms
  syms=$("$1" "$2" 2> /dev/null) || { echo "$1 cannot read $2"; return 1; }
  [ -z "$syms" ] || { echo "$2 is meant to be empty and has symbols: $(echo "$syms" | awk '{print $NF}' | tr '\n' ' ')"; return 1; }
}
for n in $MATH_FUSED; do
  if [ ! -f "$ROOT/libs/math/src/elementary/$n" ]; then
    echo "   FAIL  math: src/elementary/$n does not exist, so its exclusion is stale"
    status=1
  fi
done
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  [ -z "$triple" ] && continue
  nmt=$(nm_of "$triple")
  command -v "$nmt" > /dev/null || { echo "   FAIL  $triple: no $nmt to read the objects with"; status=1; continue; }
  # shellcheck disable=SC2046
  fpf=$(xarch_fp_cflags "$triple")
  for opt in -O0 -O2 -Os; do
    objs=""
    ok=1
    for l in $LIBS; do
      g="$B/gen/$l"
      mkdir -p "$g" "$B/libm/$triple$opt/$l"
      [ -d "$g/generated" ] || make -s -C "$ROOT/libs/$l" libver-gen BUILD_DIR="$g" > "$B/gen-$l.log" 2>&1
      while IFS= read -r src; do
        o="$B/libm/$triple$opt/$l/$(echo "${src#"$ROOT/libs/$l/src/"}" | tr / _).o"
        # shellcheck disable=SC2086
        if ! "$cc" -std=c17 $opt -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -fno-math-errno $fpf \
          -fPIC -fvisibility=hidden -DGMATH_BUILD -I"$ROOT/libs/$l/include" -I"$g/generated" $(dep_includes "$l") \
          -c "$src" -o "$o" 2> "$o.err"; then
          echo "   FAIL  $triple $opt: cannot build $src (see $o.err)"
          ok=0; status=1
        elif [ "$l" = math ] && math_fused_empty "$triple" "$o"; then
          if ! out=$(no_symbols "$nmt" "$o"); then
            echo "   FAIL  $triple $opt: $out"
            status=1
          fi
          continue
        fi
        objs="$objs $o"
      done < <(find "$ROOT/libs/$l/src" -name '*.c' | sort)
    done
    [ "$ok" -eq 1 ] || continue
    # shellcheck disable=SC2086
    if out=$(NM="$nmt" "$GATEL" $objs 2>&1); then
      printf "   ok    %-22s %-3s %s\n" "$triple" "$opt" "$out"
    else
      echo "$out" | sed 's/^/   | /'
      echo "   FAIL  $triple $opt: a libm symbol in the objects"
      status=1
    fi
  done
  # The plant: a builtin that has to be a call, built for this target, must be refused.
  printf 'double libm_plant(double x) { return __builtin_sin(x); }\n' > "$B/libm-plant-$triple.c"
  # shellcheck disable=SC2086
  "$cc" -std=c17 -O2 $fpf -c "$B/libm-plant-$triple.c" -o "$B/libm-plant-$triple.o" 2> "$B/libm-plant-$triple.err"
  if out=$(NM="$nmt" "$GATEL" "$B/libm-plant-$triple.o" 2>&1); then
    echo "   FAIL  planted: a __builtin_sin built for $triple passed the libm gate"
    status=1
  elif echo "$out" | grep -q 'libm function sin is referenced'; then
    echo "   ok    planted: a __builtin_sin built for $triple is refused, naming sin"
  else
    echo "$out" | sed 's/^/   | /'
    echo "   FAIL  planted: the libm gate refused the $triple fixture without naming sin"
    status=1
  fi
  # The exclusion of math's fused copies: only by name, only where they are empty, and only while they are.
  mkdir -p "$B/libm-fused/$triple"
  printf 'typedef int nothing_here;\n' > "$B/libm-fused/empty.c"
  for n in $MATH_FUSED; do
    o="$B/libm-fused/$triple/elementary_$n.o"
    cp "$B/libm-plant-$triple.o" "$o"
    if [ "$triple" = x86_64-linux-gnu ]; then
      if math_fused_empty "$triple" "$o"; then
        echo "   FAIL  control: $n is left out of the libm gate on $triple, where it has code"
        status=1
      else
        echo "   ok    control: $n is not left out on $triple, where it has code"
      fi
    elif ! math_fused_empty "$triple" "$o"; then
      echo "   FAIL  control: $n is not recognized on $triple"
      status=1
    elif out=$(no_symbols "$nmt" "$o"); then
      echo "   FAIL  planted: $n with a symbol passed as empty on $triple"
      status=1
    elif echo "$out" | grep -q "elementary_$n.o is meant to be empty and has symbols:.*sin"; then
      echo "   ok    planted: $n with a symbol is refused on $triple, naming it"
    else
      echo "$out" | sed 's/^/   | /'
      echo "   FAIL  planted: $n with a symbol was refused on $triple without being named"
      status=1
    fi
  done
  o="$B/libm-fused/$triple/elementary_plant_empty.c.o"
  # shellcheck disable=SC2086
  "$cc" -std=c17 -O2 $fpf -c "$B/libm-fused/empty.c" -o "$o" 2> "$o.err"
  if math_fused_empty "$triple" "$o"; then
    echo "   FAIL  planted: an empty object under another name is left out on $triple"
    status=1
  elif out=$(NM="$nmt" "$GATEL" "$o" 2>&1); then
    echo "   FAIL  planted: an empty object under another name passed the libm gate on $triple"
    status=1
  elif echo "$out" | grep -q 'read no symbols from .*elementary_plant_empty'; then
    echo "   ok    planted: an empty object under another name is refused on $triple, naming it"
  else
    echo "$out" | sed 's/^/   | /'
    echo "   FAIL  planted: the empty object was refused on $triple without being named"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "6. the shape-geometry hash gate (libs/shape-geometry: curves, bounds, paths, the hash spelling)"
GEOM="$ROOT/libs/shape-geometry"
gg="$B/gen/geom-hash"
mkdir -p "$gg"
if ! make -s -C "$GEOM" libver-gen BUILD_DIR="$gg" > "$B/gen-geom-hash.log" 2>&1; then
  echo "   FAIL  shape-geometry: could not write libver_gen.h (see $B/gen-geom-hash.log)"
  status=1
fi
# The stand-in allocator header must declare what cutil's does.
declared() {
  perl -0777 -pe 's{/\*.*?\*/}{}gs; s{//[^\n]*}{}g; s{\bGCU_API\b}{}g' "$1" \
    | perl -0777 -ne 'print "$1\n" while /(typedef\s+struct\s+GCU_Allocator\s*\{.*?\}\s*GCU_Allocator\s*;)/gs; print "$1\n" while /((?:const\s+GCU_Allocator|void)\s*\*?\s*gcu_allocator_(?:default|malloc|calloc|realloc|free)\s*\([^;]*;)/gs' \
    | tr -d ' \t\n' | sed 's/;/;\n/g' | sort
}
CUTIL_ALLOC="$ROOT/libs/cutil/include/ghoti.io/cutil/allocator.h"
if [ -f "$CUTIL_ALLOC" ] && command -v perl > /dev/null; then
  if [ "$(declared "$CUTIL_ALLOC")" = "$(declared "$HERE/shape-stubs/ghoti.io/cutil/allocator.h")" ] \
    && [ -n "$(declared "$CUTIL_ALLOC")" ]; then
    echo "   ok    the allocator stand-in declares what cutil's header declares"
  else
    echo "   FAIL  shape-stubs/ghoti.io/cutil/allocator.h differs from cutil's declarations"
    status=1
  fi
  # The plant: a stand-in with one member renamed must be refused.
  sed 's/realloc_fn/reallocate_fn/' "$HERE/shape-stubs/ghoti.io/cutil/allocator.h" > "$B/stub-plant.h"
  if [ "$(declared "$CUTIL_ALLOC")" = "$(declared "$B/stub-plant.h")" ]; then
    echo "   FAIL  planted: a drifted stand-in header was not noticed"
    status=1
  else
    echo "   ok    planted: a drifted stand-in header is noticed"
  fi
else
  echo "   FAIL  cannot compare the stand-in with cutil's header (no cutil checkout or no perl)"
  status=1
fi
gh_hash=$(awk '$1=="hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gh_count=$(awk '$1=="count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Masks, images and patterns story I2: the predicate section's pair, one of its own beside the first.
gp_hash=$(awk '$1=="predicate-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gp_count=$(awk '$1=="predicate-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Vertices (path vertices and the directions at them): the vertex section's pair, a third.
gv_hash=$(awk '$1=="vertex-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gv_count=$(awk '$1=="vertex-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Exact arcs story A1: the arc section's pair (arcs from every constructor and their pieces), the arc-vertex section's pair
# (the vertices of paths that hold arcs) and the conic section's pair (the conic route of rational curves and arcs).
ga_hash=$(awk '$1=="arc-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ga_count=$(awk '$1=="arc-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gw_hash=$(awk '$1=="arc-vertex-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gw_count=$(awk '$1=="arc-vertex-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gk_hash=$(awk '$1=="conic-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gk_count=$(awk '$1=="conic-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Named primitives story A2: the shapes section's pair (rect, rounded rect and ellipse with every flip pair, and the refusals).
gs_hash=$(awk '$1=="shapes-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gs_count=$(awk '$1=="shapes-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Clips and the lattice: the clip section's pair (clip results) and the lattice section's pair (the lattice enumeration).
gl_hash=$(awk '$1=="clip-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gl_count=$(awk '$1=="clip-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gt_hash=$(awk '$1=="lattice-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gt_count=$(awk '$1=="lattice-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Union clips (shapes story A3): the device box section's pair (the lattice box of random paths of every verb under random maps).
gd_hash=$(awk '$1=="devbox-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gd_count=$(awk '$1=="devbox-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Hatches: the hatch section's pair (the lines of the use, the pieces and the outline of their stroke).
gx_hash=$(awk '$1=="hatch-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gx_count=$(awk '$1=="hatch-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# The grids of tests/grid_probe.h (arcs, lattices and clips over special and ordinary arguments): one pair each.  The unit tests of the grids
# compare the host's hashes with the same lines; the probe prints them on every target.
gga_hash=$(awk '$1=="arc-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
gga_count=$(awk '$1=="arc-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggl_hash=$(awk '$1=="lattice-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggl_count=$(awk '$1=="lattice-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggc_hash=$(awk '$1=="clip-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggc_count=$(awk '$1=="clip-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggw_hash=$(awk '$1=="walk-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggw_count=$(awk '$1=="walk-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggs_hash=$(awk '$1=="shapes-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
ggs_count=$(awk '$1=="shapes-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
[ -n "$gh_hash" ] && [ -n "$gh_count" ] && [ -n "$gp_hash" ] && [ -n "$gp_count" ] && [ -n "$gv_hash" ] && [ -n "$gv_count" ] \
  && [ -n "$ga_hash" ] && [ -n "$ga_count" ] && [ -n "$gw_hash" ] && [ -n "$gw_count" ] && [ -n "$gk_hash" ] && [ -n "$gk_count" ] && [ -n "$gs_hash" ] && [ -n "$gs_count" ] \
  && [ -n "$gl_hash" ] && [ -n "$gl_count" ] && [ -n "$gt_hash" ] && [ -n "$gt_count" ] && [ -n "$gd_hash" ] && [ -n "$gd_count" ] && [ -n "$gx_hash" ] && [ -n "$gx_count" ] \
  && [ -n "$gga_hash" ] && [ -n "$gga_count" ] && [ -n "$ggl_hash" ] && [ -n "$ggl_count" ] && [ -n "$ggc_hash" ] && [ -n "$ggc_count" ] \
  && [ -n "$ggw_hash" ] && [ -n "$ggw_count" ] && [ -n "$ggs_hash" ] && [ -n "$ggs_count" ] \
  || { echo "   FAIL  a pair is missing from $GEOM/tests/corpus/geometry.hash"; status=1; }
gh_want="$gh_hash $gh_count $gp_hash $gp_count $gv_hash $gv_count $ga_hash $ga_count $gw_hash $gw_count $gk_hash $gk_count $gs_hash $gs_count $gl_hash $gl_count $gt_hash $gt_count $gd_hash $gd_count $gx_hash $gx_count $gga_hash $gga_count $ggl_hash $ggl_count $ggc_hash $ggc_count $ggw_hash $ggw_count $ggs_hash $ggs_count"
# Story 6: the rotation constructors call math's sine and cosine, so the probe is built with
# math's sources too (section 4's generated header directory is $mg).
GFLAGS="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -DGSHGEOM_BUILD -DGMATH_BUILD -I$GEOM/include -I$gg/generated -I$MATH/include -I$mg/generated -I$HERE/shape-stubs"

# geom_run TRIPLE CC QEMU TAG FLAGS... -> prints "HASH COUNT PREDICATE_HASH PREDICATE_COUNT VERTEX_HASH VERTEX_COUNT ARC_HASH ARC_COUNT ARC_VERTEX_HASH ARC_VERTEX_COUNT CONIC_HASH CONIC_COUNT SHAPES_HASH SHAPES_COUNT CLIP_HASH CLIP_COUNT LATTICE_HASH LATTICE_COUNT HATCH_HASH HATCH_COUNT"
geom_run() {
  local triple=$1 cc=$2 qemu=$3 tag=$4 out
  shift 4
  # shellcheck disable=SC2086
  "$cc" $GFLAGS "$@" "$GEOM/tools/corpus-hash.c" $(find "$GEOM/src" -name '*.c' | sort) "$MATH"/src/elementary/*.c \
    "$HERE/shape-stubs/cutil-allocator-stub.c" -o "$B/geom-$tag-$triple" 2> "$B/geom-$tag-$triple.err" || return 1
  xarch_run "$triple" "$qemu" "$B/geom-$tag-$triple" > "$B/geom-$tag-$triple.txt" 2>> "$B/geom-$tag-$triple.err" || return 1
  awk '/^shape-geometry.hash/{h=$2} /^shape-geometry.count/{c=$2} /^shape-geometry.predicate-hash/{ph=$2} /^shape-geometry.predicate-count/{pc=$2}
    /^shape-geometry.vertex-hash/{vh=$2} /^shape-geometry.vertex-count/{vc=$2}
    /^shape-geometry.arc-hash/{ah=$2} /^shape-geometry.arc-count/{ac=$2}
    /^shape-geometry.arc-vertex-hash/{wh=$2} /^shape-geometry.arc-vertex-count/{wc=$2}
    /^shape-geometry.conic-hash/{kh=$2} /^shape-geometry.conic-count/{kc=$2}
    /^shape-geometry.shapes-hash/{sh=$2} /^shape-geometry.shapes-count/{sc=$2}
    /^shape-geometry.clip-hash/{lh=$2} /^shape-geometry.clip-count/{lc=$2}
    /^shape-geometry.lattice-hash/{th=$2} /^shape-geometry.lattice-count/{tc=$2}
    /^shape-geometry.devbox-hash/{dh=$2} /^shape-geometry.devbox-count/{dc=$2}
    /^shape-geometry.hatch-hash/{xh=$2} /^shape-geometry.hatch-count/{xc=$2}
    /^shape-geometry.arc-grid-hash/{gah=$2} /^shape-geometry.arc-grid-count/{gac=$2}
    /^shape-geometry.lattice-grid-hash/{glh=$2} /^shape-geometry.lattice-grid-count/{glc=$2}
    /^shape-geometry.clip-grid-hash/{gch=$2} /^shape-geometry.clip-grid-count/{gcc=$2}
    /^shape-geometry.walk-grid-hash/{gwh=$2} /^shape-geometry.walk-grid-count/{gwc=$2}
    /^shape-geometry.shapes-grid-hash/{gsh=$2} /^shape-geometry.shapes-grid-count/{gsc=$2}
    END{if (h != "" && ph != "" && vh != "" && ah != "" && wh != "" && kh != "" && sh != "" && lh != "" && th != "" && dh != "" && xh != "" && gah != "" && glh != "" && gch != "" && gwh != "" && gsh != "") print h, c, ph, pc, vh, vc, ah, ac, wh, wc, kh, kc, sh, sc, lh, lc, th, tc, dh, dc, xh, xc, gah, gac, glh, glc, gch, gcc, gwh, gwc, gsh, gsc}' "$B/geom-$tag-$triple.txt"
}

declare -A GOK GPLANT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  GOK[$triple]=$(geom_run "$triple" "$cc" "$qemu" ok $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the shape-geometry probe (see $B/geom-ok-$triple.err)"; status=1; GOK[$triple]=""; }
  # shellcheck disable=SC2046
  GPLANT[$triple]=$(geom_run "$triple" "$cc" "$qemu" plant -DSHAPE_GEOM_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted shape-geometry probe"; status=1; GPLANT[$triple]=""; }
done <<EOT
$XARCH_TARGETS
EOT

# geom_gate PLANTED_TRIPLE -> 0 if every target prints the committed hash and count.
geom_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${GPLANT[$triple]:-}; else got=${GOK[$triple]:-}; fi
    if [ -n "$got" ] && [ "$got" = "$gh_want" ]; then
      printf "   ok    %-22s %s\n" "$triple" "$got"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "${got:-none}" "$gh_want"
      rc=1
    fi
  done <<EOT2
$XARCH_TARGETS
EOT2
  return $rc
}

echo " a. every target prints the committed hash"
geom_gate "" || status=1

echo " b. the controls: the probe sees what the flags prevent"
gbare=$(geom_run i686-linux-gnu i686-linux-gnu-gcc qemu-i386 bare) || gbare=""
if [ -n "$gbare" ] && [ "$gbare" != "$gh_want" ]; then
  echo "   ok    i686 without -msse2 -mfpmath=sse prints $gbare, not the committed hash"
else
  echo "   FAIL  i686 without the SSE flags printed '${gbare:-nothing}': the hash cannot see x87"
  status=1
fi
gfused=$(geom_run aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 fused -ffp-contract=fast) || gfused=""
if [ -n "$gfused" ] && [ "$gfused" != "$gh_want" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints $gfused, not the committed hash"
else
  echo "   FAIL  aarch64 with contraction on printed '${gfused:-nothing}': the hash cannot see a fused multiply-add"
  status=1
fi

echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if geom_gate "$triple" > "$B/geom-planted-$triple.txt" 2>&1; then
    echo "   FAIL  the shape-geometry gate passed with a bit flipped on $triple: it checks nothing there"
    status=1
  elif grep -q "FAIL  $triple " "$B/geom-planted-$triple.txt" \
    && [ "$(grep -c FAIL "$B/geom-planted-$triple.txt")" -eq 1 ]; then
    echo "   ok    $triple: caught, and only $triple named"
  else
    sed 's/^/   | /' "$B/geom-planted-$triple.txt"
    echo "   FAIL  the shape-geometry gate failed, but not on $triple alone"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "7. the shape-cpu hash gate (libs/shape-cpu: coverage under both fill rules, CAP-6, and the sink's renders, story 13b)"
CPU="$ROOT/libs/shape-cpu"
gc="$B/gen/cpu-hash"
mkdir -p "$gc"
if ! make -s -C "$CPU" libver-gen BUILD_DIR="$gc" > "$B/gen-cpu-hash.log" 2>&1; then
  echo "   FAIL  shape-cpu: could not write libver_gen.h (see $B/gen-cpu-hash.log)"
  status=1
fi
ch_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/coverage.hash")
ch_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/coverage.hash")
[ -n "$ch_hash" ] && [ -n "$ch_count" ] || { echo "   FAIL  no committed hash in $CPU/tests/corpus/coverage.hash"; status=1; }
cr_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/render.hash")
cr_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/render.hash")
[ -n "$cr_hash" ] && [ -n "$cr_count" ] || { echo "   FAIL  no committed renders in $CPU/tests/corpus/render.hash"; status=1; }
# Strokes story S4c: the dense cells of the exact union step, a pair of their own (tests/corpus/dense.hash).
cd_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/dense.hash")
cd_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/dense.hash")
[ -n "$cd_hash" ] && [ -n "$cd_count" ] || { echo "   FAIL  no committed dense cells in $CPU/tests/corpus/dense.hash"; status=1; }
# What a probe must print: the coverage part's hash and count, then the renders', then the dense cells' (story 13b, S4c).
# Masks, images and patterns story I3: the fast tiers' renders, a pair of their own (tests/corpus/render-fast.hash).
cf_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/render-fast.hash")
cf_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/render-fast.hash")
[ -n "$cf_hash" ] && [ -n "$cf_count" ] || { echo "   FAIL  no committed fast renders in $CPU/tests/corpus/render-fast.hash"; status=1; }
# The filter scenes (the filter engine's primitives, in both spaces, under maps that turn and shear, and as backdrop filters): the
# renders on the default coverages and on the fast ones, a pair each (tests/corpus/filter.hash, tests/corpus/filter-fast.hash).
cl_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/filter.hash")
cl_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/filter.hash")
[ -n "$cl_hash" ] && [ -n "$cl_count" ] || { echo "   FAIL  no committed filter renders in $CPU/tests/corpus/filter.hash"; status=1; }
cx_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/filter-fast.hash")
cx_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/filter-fast.hash")
[ -n "$cx_hash" ] && [ -n "$cx_count" ] || { echo "   FAIL  no committed fast filter renders in $CPU/tests/corpus/filter-fast.hash"; status=1; }
ch_want="$ch_hash $ch_count $cr_hash $cr_count $cd_hash $cd_count $cf_hash $cf_count $cl_hash $cl_count $cx_hash $cx_count"
# The probe is built with shape-scene's sources (the sink contract and the lists), shape-geometry's (the
# flattener, the device path, the maps, the hash) and, because those call math, math's; with cutil's real
# allocator.c and atomic.c (the scene's mutex and counts are cutil's), color's sources and image's raster.c,
# as the shape-scene probe of section 8 is.
# Since story 14a the fixture set holds runs from a font, drawn through shape-scene's test glyph provider, which
# shape-scene installs as <ghoti.io/shape-scene/testing/glyph_test_provider.h>: the same path is laid out here.
mkdir -p "$B/gen/scene-testing/ghoti.io/shape-scene/testing"
cp "$ROOT/libs/shape-scene/tests/glyph_test_provider.h" "$B/gen/scene-testing/ghoti.io/shape-scene/testing/"
CPUFLAGS="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -pthread -DGSHCPU_BUILD -DGSHSCENE_BUILD -DGSHGEOM_BUILD -DGMATH_BUILD -DGCOL_BUILD -DGIMG_BUILD -I$CPU/include -I$gc/generated $CPU_DEP_INCLUDES -I$B/gen/scene-testing -I$GEOM/include -I$gg/generated -I$MATH/include -I$mg/generated"

# cpu_run TRIPLE CC QEMU TAG FLAGS... -> prints "HASH COUNT RENDER-HASH RENDER-COUNT DENSE-HASH DENSE-COUNT FAST-HASH FAST-COUNT FILTER-HASH FILTER-COUNT FILTER-FAST-HASH FILTER-FAST-COUNT"
cpu_run() {
  local triple=$1 cc=$2 qemu=$3 tag=$4 out
  shift 4
  # shellcheck disable=SC2086
  "$cc" $CPUFLAGS "$@" "$CPU/tools/corpus-hash.c" $(find "$CPU/src" -name '*.c' | sort) $(find "$ROOT/libs/shape-scene/src" -name '*.c' | sort) \
    $(find "$GEOM/src" -name '*.c' | sort) "$MATH"/src/elementary/*.c "$ROOT/libs/cutil/src/allocator.c" "$ROOT/libs/cutil/src/atomic.c" "$ROOT/libs/cutil/src/utf.c" \
    $(find "$ROOT/libs/color/src" -name '*.c' | sort) $SECURITY_SOURCES "$ROOT/libs/image/src/raster/raster.c" "$ROOT/libs/image/src/core/allocator.c" "$ROOT/libs/image/src/core/budget.c" "$ROOT/libs/image/src/core/color_desc.c" "$ROOT/libs/image/src/core/struct_header.c" \
    -o "$B/cpu-$tag-$triple" 2> "$B/cpu-$tag-$triple.err" || return 1
  xarch_run "$triple" "$qemu" "$B/cpu-$tag-$triple" > "$B/cpu-$tag-$triple.txt" 2>> "$B/cpu-$tag-$triple.err" || return 1
  awk '/^shape-cpu.hash/{h=$2} /^shape-cpu.count/{c=$2} /^shape-cpu.render-hash/{rh=$2} /^shape-cpu.render-count/{rc=$2}
    /^shape-cpu.dense-hash/{dh=$2} /^shape-cpu.dense-count/{dc=$2}
    /^shape-cpu.render-fast-hash/{fh=$2} /^shape-cpu.render-fast-count/{fc=$2}
    /^shape-cpu.filter-hash/{lh=$2} /^shape-cpu.filter-count/{lc=$2}
    /^shape-cpu.filter-fast-hash/{xh=$2} /^shape-cpu.filter-fast-count/{xc=$2}
    END{if (h != "" && rh != "" && dh != "" && fh != "" && lh != "" && xh != "") print h, c, rh, rc, dh, dc, fh, fc, lh, lc, xh, xc}' "$B/cpu-$tag-$triple.txt"
}

declare -A COK CPLANT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  COK[$triple]=$(cpu_run "$triple" "$cc" "$qemu" ok $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the shape-cpu probe (see $B/cpu-ok-$triple.err)"; status=1; COK[$triple]=""; }
  # shellcheck disable=SC2046
  CPLANT[$triple]=$(cpu_run "$triple" "$cc" "$qemu" plant -DSHAPE_CPU_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted shape-cpu probe"; status=1; CPLANT[$triple]=""; }
done <<EOT
$XARCH_TARGETS
EOT

# cpu_gate PLANTED_TRIPLE -> 0 if every target prints the committed hash and count.
cpu_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${CPLANT[$triple]:-}; else got=${COK[$triple]:-}; fi
    if [ -n "$got" ] && [ "$got" = "$ch_want" ]; then
      printf "   ok    %-22s %s\n" "$triple" "$got"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "${got:-none}" "$ch_want"
      rc=1
    fi
  done <<EOT2
$XARCH_TARGETS
EOT2
  return $rc
}

echo " a. every target prints the committed hashes (coverage, then the renders, the dense cells, the fast renders, the filter scenes)"
cpu_gate "" || status=1
# Which render differs, when one does: the probe's lines against the committed goldens.
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  [ -f "$B/cpu-ok-$triple.txt" ] || continue
  awk '$1=="shape-cpu.render"{print $2, $3, $4}' "$B/cpu-ok-$triple.txt" > "$B/cpu-renders-$triple.txt"
  if ! awk '$1=="render"{print $2, $3, $4}' "$CPU/tests/corpus/render.hash" | diff -q - "$B/cpu-renders-$triple.txt" > /dev/null; then
    echo "   | $triple: these renders differ from the goldens:"
    awk '$1=="render"{print $2, $3, $4}' "$CPU/tests/corpus/render.hash" | diff - "$B/cpu-renders-$triple.txt" | sed -n 's/^> /   |   /p'
  fi
  # The same for the filter scenes, on each tier: which scene and format, so that a difference is a place to look.
  for tier in filter filter-fast; do
    awk -v t="shape-cpu.$tier" '$1==t{print $2, $3, $4}' "$B/cpu-ok-$triple.txt" > "$B/cpu-$tier-$triple.txt"
    if ! awk '$1=="render"{print $2, $3, $4}' "$CPU/tests/corpus/$tier.hash" | diff -q - "$B/cpu-$tier-$triple.txt" > /dev/null; then
      echo "   | $triple: these $tier renders differ from the goldens:"
      awk '$1=="render"{print $2, $3, $4}' "$CPU/tests/corpus/$tier.hash" | diff - "$B/cpu-$tier-$triple.txt" | sed -n 's/^> /   |   /p'
    fi
  done
done <<EOT
$XARCH_TARGETS
EOT

echo " b. the control: the probe sees a byte-order slip"
# The coverage path has no floating point; what its part can see is byte order and word size, so
# the control folds each result in the host's own byte order: the same stream as the real one on
# a little-endian target, another on a big-endian one (the render part's fold too).
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  cn=$(cpu_run "$triple" "$cc" "$qemu" native -DSHAPE_CPU_CONTROL_NATIVE_ORDER $(xarch_fp_cflags "$triple")) || cn=""
  case "$triple" in
    s390x*|powerpc*|sparc*) want_same=0 ;;
    *) want_same=1 ;;
  esac
  if [ -z "$cn" ]; then
    echo "   FAIL  $triple: the byte-order control did not build or run"
    status=1
  elif [ $want_same -eq 1 ] && [ "$cn" = "$ch_want" ]; then
    echo "   ok    $triple (little-endian): the native-order control prints the committed hashes"
  elif [ $want_same -eq 0 ] && [ "$cn" != "$ch_want" ]; then
    echo "   ok    $triple (big-endian): the native-order control prints $cn, not the committed hashes"
  else
    echo "   FAIL  $triple: the native-order control printed '$cn' (committed $ch_want): the probe cannot see byte order there"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

echo " b2. the controls of the render part: it sees what the flags prevent"
# The compositor is double arithmetic and its transfers are gmath_pow, so x87 excess precision and a
# fused multiply-add change renders: without the flags the render hash must differ (the coverage part
# cannot, so only the render hash is compared).
cbare=$(cpu_run i686-linux-gnu i686-linux-gnu-gcc qemu-i386 bare) || cbare=""
if [ -n "$cbare" ] && [ "$(echo "$cbare" | cut -d' ' -f3)" != "$cr_hash" ]; then
  echo "   ok    i686 without -msse2 -mfpmath=sse prints the render hash $(echo "$cbare" | cut -d' ' -f3), not the committed one"
else
  echo "   FAIL  i686 without the SSE flags printed '${cbare:-nothing}': the render hash cannot see x87"
  status=1
fi
cfused=$(cpu_run aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 fused -ffp-contract=fast) || cfused=""
if [ -n "$cfused" ] && [ "$(echo "$cfused" | cut -d' ' -f3)" != "$cr_hash" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints the render hash $(echo "$cfused" | cut -d' ' -f3), not the committed one"
else
  echo "   FAIL  aarch64 with contraction on printed '${cfused:-nothing}': the render hash cannot see a fused multiply-add"
  status=1
fi
# The filter engine is the same arithmetic (and gmath_exp, gmath_pow, gmath_sqrt, gmath_sin and gmath_cos), so its scenes' hashes must see
# both controls as well, on both tiers: a filter hash that a control leaves alone would not be seeing the engine.
if [ -n "$cbare" ] && [ "$(echo "$cbare" | cut -d' ' -f9)" != "$cl_hash" ] && [ "$(echo "$cbare" | cut -d' ' -f11)" != "$cx_hash" ]; then
  echo "   ok    i686 without the SSE flags prints the filter hashes $(echo "$cbare" | cut -d' ' -f9) and $(echo "$cbare" | cut -d' ' -f11), not the committed ones"
else
  echo "   FAIL  i686 without the SSE flags printed '${cbare:-nothing}': the filter hashes cannot see x87"
  status=1
fi
if [ -n "$cfused" ] && [ "$(echo "$cfused" | cut -d' ' -f9)" != "$cl_hash" ] && [ "$(echo "$cfused" | cut -d' ' -f11)" != "$cx_hash" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints the filter hashes $(echo "$cfused" | cut -d' ' -f9) and $(echo "$cfused" | cut -d' ' -f11), not the committed ones"
else
  echo "   FAIL  aarch64 with contraction on printed '${cfused:-nothing}': the filter hashes cannot see a fused multiply-add"
  status=1
fi

echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
# The one build flips a bit in a result of each part; the gate below sees the whole, and this shows each part's own value moved (the
# coverage, the renders, the dense cells, the fast renders, the filter scenes and the fast filter scenes): a part that did not move is a
# part the probe does not read.
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  moved=1
  for field in 1 3 5 7 9 11; do
    if [ -z "${CPLANT[$triple]:-}" ] || [ "$(echo "${CPLANT[$triple]}" | cut -d' ' -f$field)" = "$(echo "$ch_want" | cut -d' ' -f$field)" ]; then
      echo "   FAIL  $triple: the planted bit left field $field of the probe's line as committed ($(echo "$ch_want" | cut -d' ' -f$field))"
      moved=0
      status=1
    fi
  done
  [ $moved -eq 1 ] && echo "   ok    $triple: the planted bit moves the hash of every part (coverage, renders, dense, fast, filter, fast filter)"
done <<EOT
$XARCH_TARGETS
EOT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if cpu_gate "$triple" > "$B/cpu-planted-$triple.txt" 2>&1; then
    echo "   FAIL  the shape-cpu gate passed with a bit flipped on $triple: it checks nothing there"
    status=1
  elif grep -q "FAIL  $triple " "$B/cpu-planted-$triple.txt" \
    && [ "$(grep -c FAIL "$B/cpu-planted-$triple.txt")" -eq 1 ]; then
    echo "   ok    $triple: caught, and only $triple named"
  else
    sed 's/^/   | /' "$B/cpu-planted-$triple.txt"
    echo "   FAIL  the shape-cpu gate failed, but not on $triple alone"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "8. the shape-scene hash gate (libs/shape-scene: resources and lists, the waist: CAP-13, CAP-16)"
SCENE="$ROOT/libs/shape-scene"
gsc="$B/gen/scene-hash"
mkdir -p "$gsc"
if ! make -s -C "$SCENE" libver-gen BUILD_DIR="$gsc" > "$B/gen-scene-hash.log" 2>&1; then
  echo "   FAIL  shape-scene: could not write libver_gen.h (see $B/gen-scene-hash.log)"
  status=1
fi
sh_hash=$(awk '$1=="hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sh_count=$(awk '$1=="count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Strokes story S1: the stroke section's hash and count, a pair of their own, compared with the others.
st_hash=$(awk '$1=="stroke-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
st_count=$(awk '$1=="stroke-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Color-paint story P4 and the placeholder section: the plane's and the placeholders' pairs, one of their own each.
sp_hash=$(awk '$1=="plane-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sp_count=$(awk '$1=="plane-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
sk_hash=$(awk '$1=="placeholder-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sk_count=$(awk '$1=="placeholder-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
[ -n "$sh_hash" ] && [ -n "$sh_count" ] && [ -n "$st_hash" ] && [ -n "$st_count" ] && [ -n "$sp_hash" ] && [ -n "$sp_count" ] \
  && [ -n "$sk_hash" ] && [ -n "$sk_count" ] || { echo "   FAIL  a pair is missing from $SCENE/tests/corpus/scene.hash"; status=1; }
# Masks, images and patterns stories I1, I2 and M1: the image section's, the image-paint section's and the mask section's pairs.
si_hash=$(awk '$1=="image-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
si_count=$(awk '$1=="image-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
sm_hash=$(awk '$1=="image-paint-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sm_count=$(awk '$1=="image-paint-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
sx_hash=$(awk '$1=="mask-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sx_count=$(awk '$1=="mask-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Named primitives story A2: the primitives section's pair (primitives of every kind and flip pair through the store, paths of arcs).
sr_hash=$(awk '$1=="primitive-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sr_count=$(awk '$1=="primitive-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# The pattern section's pair (pattern paints and their tiles through the store).
sn_hash=$(awk '$1=="pattern-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sn_count=$(awk '$1=="pattern-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Union clips (shapes story A3): the clip-union section's pair (unions through the store, lists, verdicts and dispositions).
su_hash=$(awk '$1=="clipunion-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
su_count=$(awk '$1=="clipunion-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# The hatch section's pair (hatch paints, the notice, the bounds and the test sink's lines and pieces).
sy_hash=$(awk '$1=="hatch-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
sy_count=$(awk '$1=="hatch-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
[ -n "$si_hash" ] && [ -n "$si_count" ] && [ -n "$sm_hash" ] && [ -n "$sm_count" ] && [ -n "$sx_hash" ] && [ -n "$sx_count" ] && [ -n "$sr_hash" ] && [ -n "$sr_count" ] \
  && [ -n "$sn_hash" ] && [ -n "$sn_count" ] && [ -n "$su_hash" ] && [ -n "$su_count" ] && [ -n "$sy_hash" ] && [ -n "$sy_count" ] \
  || { echo "   FAIL  an image, mask, primitive or pattern pair is missing from $SCENE/tests/corpus/scene.hash"; status=1; }
sh_want="$sh_hash $sh_count $st_hash $st_count $sp_hash $sp_count $sk_hash $sk_count $si_hash $si_count $sm_hash $sm_count $sx_hash $sx_count $sr_hash $sr_count $sn_hash $sn_count $su_hash $su_count $sy_hash $sy_count"
# The probe is built with shape-scene's sources, shape-geometry's (the paths, the maps, the hash) and, because
# those call math, math's, and cutil's real allocator.c and atomic.c (the scene's mutex is cutil's header-only GCU_MUTEX_T and its
# reference counts are cutil's GCU_Atomic_Size, on every target; no stand-in is used here).
SCFLAGS="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -pthread -DGSHSCENE_BUILD -DGSHGEOM_BUILD -DGMATH_BUILD -DGCOL_BUILD -DGIMG_BUILD -I$SCENE/include -I$gsc/generated -I$GEOM/include -I$gg/generated -I$MATH/include -I$mg/generated -I$ROOT/libs/cutil/include -I$B/gen/cutil/include -I$ROOT/libs/color/include -I$B/gen/color/generated -I$ROOT/libs/security/include -I$B/gen/security/generated -I$ROOT/libs/image/include -I$B/gen/image/generated"

# scene_run TRIPLE CC QEMU TAG FLAGS... -> prints "HASH COUNT STROKE_HASH STROKE_COUNT PLANE_HASH PLANE_COUNT PLACEHOLDER_HASH PLACEHOLDER_COUNT IMAGE_HASH IMAGE_COUNT IMAGE_PAINT_HASH IMAGE_PAINT_COUNT MASK_HASH MASK_COUNT PRIMITIVE_HASH PRIMITIVE_COUNT PATTERN_HASH PATTERN_COUNT HATCH_HASH HATCH_COUNT"
scene_run() {
  local triple=$1 cc=$2 qemu=$3 tag=$4 out
  shift 4
  # shellcheck disable=SC2086
  "$cc" $SCFLAGS "$@" "$SCENE/tools/corpus-hash.c" $(find "$SCENE/src" -name '*.c' | sort) $(find "$GEOM/src" -name '*.c' | sort) "$MATH"/src/elementary/*.c \
    "$ROOT/libs/cutil/src/allocator.c" "$ROOT/libs/cutil/src/atomic.c" "$ROOT/libs/cutil/src/utf.c" $(find "$ROOT/libs/color/src" -name '*.c' | sort) $SECURITY_SOURCES \
    "$ROOT/libs/image/src/raster/raster.c" "$ROOT/libs/image/src/core/allocator.c" "$ROOT/libs/image/src/core/budget.c" \
    "$ROOT/libs/image/src/core/color_desc.c" "$ROOT/libs/image/src/core/struct_header.c" -o "$B/scene-$tag-$triple" 2> "$B/scene-$tag-$triple.err" || return 1
  xarch_run "$triple" "$qemu" "$B/scene-$tag-$triple" > "$B/scene-$tag-$triple.txt" 2>> "$B/scene-$tag-$triple.err" || return 1
  awk '$1=="shape-scene.hash"{h=$2} $1=="shape-scene.count"{c=$2} $1=="shape-scene.stroke-hash"{sh=$2} $1=="shape-scene.stroke-count"{sc=$2}
       $1=="shape-scene.plane-hash"{ph=$2} $1=="shape-scene.plane-count"{pc=$2}
       $1=="shape-scene.placeholder-hash"{kh=$2} $1=="shape-scene.placeholder-count"{kc=$2}
       $1=="shape-scene.image-hash"{ih=$2} $1=="shape-scene.image-count"{ic=$2}
       $1=="shape-scene.image-paint-hash"{mh=$2} $1=="shape-scene.image-paint-count"{mc=$2}
       $1=="shape-scene.mask-hash"{xh=$2} $1=="shape-scene.mask-count"{xc=$2}
       $1=="shape-scene.primitive-hash"{rh=$2} $1=="shape-scene.primitive-count"{rc=$2}
       $1=="shape-scene.pattern-hash"{nh=$2} $1=="shape-scene.pattern-count"{nc=$2}
       $1=="shape-scene.clipunion-hash"{uh=$2} $1=="shape-scene.clipunion-count"{uc=$2}
       $1=="shape-scene.hatch-hash"{yh=$2} $1=="shape-scene.hatch-count"{yc=$2}
       END{if (h != "" && sh != "" && ph != "" && kh != "" && ih != "" && mh != "" && xh != "" && rh != "" && nh != "" && uh != "" && yh != "") print h, c, sh, sc, ph, pc, kh, kc, ih, ic, mh, mc, xh, xc, rh, rc, nh, nc, uh, uc, yh, yc}' "$B/scene-$tag-$triple.txt"
}

declare -A SOK SPLANT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  SOK[$triple]=$(scene_run "$triple" "$cc" "$qemu" ok $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the shape-scene probe (see $B/scene-ok-$triple.err)"; status=1; SOK[$triple]=""; }
  # shellcheck disable=SC2046
  SPLANT[$triple]=$(scene_run "$triple" "$cc" "$qemu" plant -DSHAPE_SCENE_PLANT_BIT $(xarch_fp_cflags "$triple")) \
    || { echo "   FAIL  $triple: cannot build or run the planted shape-scene probe"; status=1; SPLANT[$triple]=""; }
done <<EOT
$XARCH_TARGETS
EOT

# scene_gate PLANTED_TRIPLE -> 0 if every target prints the committed hash and count.
scene_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${SPLANT[$triple]:-}; else got=${SOK[$triple]:-}; fi
    if [ -n "$got" ] && [ "$got" = "$sh_want" ]; then
      printf "   ok    %-22s %s\n" "$triple" "$got"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "${got:-none}" "$sh_want"
      rc=1
    fi
  done <<EOT2
$XARCH_TARGETS
EOT2
  return $rc
}

echo " a. every target prints the committed hash"
scene_gate "" || status=1

echo " b. the controls: the probe sees what the flags prevent (its maps are products and sums of inexact doubles)"
sbare=$(scene_run i686-linux-gnu i686-linux-gnu-gcc qemu-i386 bare) || sbare=""
if [ -n "$sbare" ] && [ "$sbare" != "$sh_want" ]; then
  echo "   ok    i686 without -msse2 -mfpmath=sse prints $sbare, not the committed hash"
else
  echo "   FAIL  i686 without the SSE flags printed '${sbare:-nothing}': the hash cannot see x87"
  status=1
fi
sfused=$(scene_run aarch64-linux-gnu aarch64-linux-gnu-gcc qemu-aarch64 fused -ffp-contract=fast) || sfused=""
if [ -n "$sfused" ] && [ "$sfused" != "$sh_want" ]; then
  echo "   ok    aarch64 with -ffp-contract=fast prints $sfused, not the committed hash"
else
  echo "   FAIL  aarch64 with contraction on printed '${sfused:-nothing}': the hash cannot see a fused multiply-add"
  status=1
fi

echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if scene_gate "$triple" > "$B/scene-planted-$triple.txt" 2>&1; then
    echo "   FAIL  the shape-scene gate passed with a bit flipped on $triple: it checks nothing there"
    status=1
  elif grep -q "FAIL  $triple " "$B/scene-planted-$triple.txt" \
    && [ "$(grep -c FAIL "$B/scene-planted-$triple.txt")" -eq 1 ]; then
    echo "   ok    $triple: caught, and only $triple named"
  else
    sed 's/^/   | /' "$B/scene-planted-$triple.txt"
    echo "   FAIL  the shape-scene gate failed, but not on $triple alone"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "9. the font provider's hash gate (libs/font: AD-5 and AD-1 through shape-cpu, story 14b)"
FONT="$ROOT/libs/font"
gf="$B/gen/font-hash"
mkdir -p "$gf"
for lib in font compress security unicode; do
  make -s -C "$ROOT/libs/$lib" SKIP_DEP_CHECK=1 BUILD_DIR="$gf/$lib" "$gf/$lib/generated/ghoti.io/$lib/libver_gen.h" \
    > "$B/gen-font-$lib.log" 2>&1 || { echo "   FAIL  $lib: could not write libver_gen.h (see $B/gen-font-$lib.log)"; status=1; }
done
fh_hash=$(awk '$1=="hash"{print $2}' "$FONT/tests/data/golden/scene.hash")
fh_count=$(awk '$1=="count"{print $2}' "$FONT/tests/data/golden/scene.hash")
# Strokes story S5: stroked text, a pair of its own beside the first (stroke-hash, stroke-count; stroke-fixture lines).
fs_hash=$(awk '$1=="stroke-hash"{print $2}' "$FONT/tests/data/golden/scene.hash")
fs_count=$(awk '$1=="stroke-count"{print $2}' "$FONT/tests/data/golden/scene.hash")
[ -n "$fh_hash" ] && [ -n "$fh_count" ] && [ -n "$fs_hash" ] && [ -n "$fs_count" ] \
  || { echo "   FAIL  a pair is missing from $FONT/tests/data/golden/scene.hash"; status=1; }
fh_want="$fh_hash $fh_count $fs_hash $fs_count"
# The probe (libs/font/tools/scene-hash.c) renders seven committed fixtures through shape-cpu by both routes and
# draws glyphs directly and as one-glyph scenes, exits 1 if AD-5's or AD-1's equality fails, and prints a hash of
# the pixels.  It is built with every source of font, shape-cpu, shape-scene, shape-geometry and math, and cutil's,
# color's and image's parts as section 7 is, with cutil's file.c (a blob's destroy frees through it).  font's other dependencies (compress for gzip and WOFF, unicode for the
# shaper, the rest of cutil and image) are never reached from the probe: the link drops unreached sections
# (--gc-sections), and what is still named is given a stub that aborts, listed in $B/font-stubs-TRIPLE.c, so a
# path that reached one would fail the run rather than link the host's.  font's own sources are built with -w:
# their warnings are its make test's business, and this gate's is the bits.  The paths are integers or, on the
# general route, exact in double by construction (D2), so x87 and contraction cannot move them and there is no
# floating-point control here; the byte-order control and the plant show the gate can fail.
FONTFLAGS="-std=c17 -O2 -w -ffp-contract=off -pthread -D_FILE_OFFSET_BITS=64 -ffunction-sections -fdata-sections -DGFNT_BUILD -DGSHCPU_BUILD -DGSHSCENE_BUILD -DGSHGEOM_BUILD -DGMATH_BUILD -DGCOL_BUILD -DGIMG_BUILD -I$FONT/include -I$gf/font/generated -I$ROOT/libs/compress/include -I$gf/compress/generated -I$ROOT/libs/security/include -I$gf/security/generated -I$ROOT/libs/unicode/include -I$gf/unicode/generated -I$CPU/include -I$gc/generated $CPU_DEP_INCLUDES -I$GEOM/include -I$gg/generated -I$MATH/include -I$mg/generated"

# font_build TRIPLE CC TAG FLAGS... -> the probe at $B/font-TAG-TRIPLE, or status 1
font_build() {
  local triple=$1 cc=$2 tag=$3 bin="$B/font-$3-$1" objs="$B/font-obj-$3-$1"
  shift 3
  rm -rf "$objs"; mkdir -p "$objs"
  # The program's main: the provider's probe, or (section 10, FONT_MAIN) the success scene.
  # shellcheck disable=SC2086
  { echo "${FONT_MAIN:-$FONT/tools/scene-hash.c}"; find "$FONT/src" "$CPU/src" "$SCENE/src" "$GEOM/src" -name '*.c' | sort;
    ls "$MATH"/src/elementary/*.c; echo "$ROOT/libs/cutil/src/allocator.c"; echo "$ROOT/libs/cutil/src/atomic.c"; echo "$ROOT/libs/cutil/src/utf.c";
    echo "$ROOT/libs/cutil/src/file.c"; find "$ROOT/libs/color/src" -name '*.c' | sort; printf '%s\n' $SECURITY_SOURCES; echo "$ROOT/libs/image/src/raster/raster.c";
    echo "$ROOT/libs/image/src/core/color_desc.c"; echo "$ROOT/libs/image/src/core/struct_header.c";
    echo "$ROOT/libs/image/src/core/allocator.c"; echo "$ROOT/libs/image/src/core/budget.c"; } > "$objs/sources"
  # One object per source, named by its path so that two libraries' raster.c do not meet.
  # shellcheck disable=SC2086
  xargs -P "${JOBS:-8}" -I{} sh -c 'o=$(echo "$1" | tr / _); exec "$2" '"$FONTFLAGS $*"' -c "$1" -o "$3/$o.o"' _ {} "$cc" "$objs" \
    < "$objs/sources" 2> "$bin.err" || return 1
  printf '#include <stdio.h>\n#include <stdlib.h>\n' > "$B/font-stubs-$tag-$triple.c"
  "$cc" -pthread -Wl,--gc-sections "$objs"/*.o -o "$bin" 2> "$bin.link" && return 0
  sed -n "s/.*undefined reference to \`\\([A-Za-z0-9_]*\\)'.*/\\1/p" "$bin.link" | sort -u > "$B/font-undefined-$tag-$triple.txt"
  [ -s "$B/font-undefined-$tag-$triple.txt" ] || { cat "$bin.link" >> "$bin.err"; return 1; }
  # A stub that is reached says which, then aborts.
  awk '{printf "void %s(void);\nvoid %s(void) { fputs(\"stub reached: %s\\n\", stderr); abort(); }\n", $1, $1, $1}' \
    "$B/font-undefined-$tag-$triple.txt" >> "$B/font-stubs-$tag-$triple.c"
  # shellcheck disable=SC2086
  "$cc" -w -c "$B/font-stubs-$tag-$triple.c" -o "$objs/stubs.o" 2>> "$bin.err" \
    && "$cc" -pthread -Wl,--gc-sections "$objs"/*.o -o "$bin" 2>> "$bin.err"
}

# font_run TRIPLE QEMU TAG [ENV=VALUE...] -> prints "HASH COUNT STROKE_HASH STROKE_COUNT", or status 1 (a failed equality is a
# failed run); the fixture lines of the run are left in $B/font-TAG-TRIPLE.lines for the diagnosis below
font_run() {
  local triple=$1 qemu=$2 tag=$3 out="$B/font-$3-$1"
  shift 3
  env "$@" bash -c '. "$1"/targets.sh; xarch_run "$2" "$3" "$4" "$5"' _ "$HERE" "$triple" "$qemu" "$out" "$FONT/tests/data/fonts" \
    > "$out.txt.$$" 2>> "$out.err" || { cat "$out.txt.$$" >> "$out.err"; rm -f "$out.txt.$$"; return 1; }
  awk '$1=="font-scene.fixture"{print "fixture", $2, $3} $1=="font-scene.stroke-fixture"{print "stroke-fixture", $2, $3}' "$out.txt.$$" | sort > "$out.lines"
  awk '$1=="font-scene.hash"{h=$2} $1=="font-scene.count"{c=$2} $1=="font-scene.stroke-hash"{sh=$2} $1=="font-scene.stroke-count"{sc=$2}
       END{if (h != "" && sh != "") print h, c, sh, sc}' "$out.txt.$$"
  rm -f "$out.txt.$$"
}

declare -A FOK FPLANT
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' ')
  qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  # shellcheck disable=SC2046
  if font_build "$triple" "$cc" ok $(xarch_fp_cflags "$triple"); then
    FOK[$triple]=$(font_run "$triple" "$qemu" ok) \
      || { echo "   FAIL  $triple: the font probe failed (see $B/font-ok-$triple.err)"; status=1; FOK[$triple]=""; }
    FPLANT[$triple]=$(font_run "$triple" "$qemu" ok FONT_SCENE_PLANT=1) || FPLANT[$triple]=""
  else
    echo "   FAIL  $triple: cannot build the font probe (see $B/font-ok-$triple.err)"
    status=1; FOK[$triple]=""; FPLANT[$triple]=""
  fi
  [ -s "$B/font-undefined-ok-$triple.txt" ] \
    && echo "   |     $triple: $(wc -l < "$B/font-undefined-ok-$triple.txt") symbols the probe never reaches are stubbed (abort)"
done <<EOT
$XARCH_TARGETS
EOT

# font_gate PLANTED_TRIPLE -> 0 if every target prints the committed hash and count.
font_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${FPLANT[$triple]:-}; else got=${FOK[$triple]:-}; fi
    if [ -n "$got" ] && [ "$got" = "$fh_want" ]; then
      printf "   ok    %-22s %s\n" "$triple" "$got"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "${got:-none}" "$fh_want"
      rc=1
    fi
  done <<EOT2
$XARCH_TARGETS
EOT2
  return $rc
}

echo " a. every target prints the committed hashes (renders, then stroked text), with AD-5 and AD-1 holding there"
font_gate "" || status=1
# Which fixture differs, when one does: the probe's lines against the committed ones.
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  [ -f "$B/font-ok-$triple.lines" ] || continue
  if ! awk '$1=="fixture" || $1=="stroke-fixture"{print $1, $2, $3}' "$FONT/tests/data/golden/scene.hash" | sort | diff -q - "$B/font-ok-$triple.lines" > /dev/null; then
    echo "   FAIL  $triple: these fixtures differ from the committed ones:"
    awk '$1=="fixture" || $1=="stroke-fixture"{print $1, $2, $3}' "$FONT/tests/data/golden/scene.hash" | sort | diff - "$B/font-ok-$triple.lines" | sed -n 's/^> /   |   /p'
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

echo " b. the control: the probe sees a byte-order slip"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' '); qemu=$(echo "$qemu" | tr -d ' ')
  [ -z "$triple" ] && continue
  [ -n "${FOK[$triple]:-}" ] || continue
  fn=$(font_run "$triple" "$qemu" ok FONT_SCENE_NATIVE_ORDER=1) || fn=""
  case "$triple" in
    s390x*|powerpc*|sparc*) want_same=0 ;;
    *) want_same=1 ;;
  esac
  if [ -z "$fn" ]; then
    echo "   FAIL  $triple: the byte-order control did not run"
    status=1
  elif [ $want_same -eq 1 ] && [ "$fn" = "$fh_want" ]; then
    echo "   ok    $triple (little-endian): the native-order control prints the committed hash"
  elif [ $want_same -eq 0 ] && [ "$fn" != "$fh_want" ]; then
    echo "   ok    $triple (big-endian): the native-order control prints $fn, not the committed hash"
  else
    echo "   FAIL  $triple: the native-order control printed '$fn' (committed $fh_want): the probe cannot see byte order there"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
while IFS='|' read -r triple cc qemu desc; do
  triple=$(echo "$triple" | tr -d ' ')
  [ -z "$triple" ] && continue
  if font_gate "$triple" > "$B/font-planted-$triple.txt" 2>&1; then
    echo "   FAIL  the font gate passed with a bit flipped on $triple: it checks nothing there"
    status=1
  elif grep -q "FAIL  $triple " "$B/font-planted-$triple.txt" \
    && [ "$(grep -c FAIL "$B/font-planted-$triple.txt")" -eq 1 ]; then
    echo "   ok    $triple: caught, and only $triple named"
  else
    sed 's/^/   | /' "$B/font-planted-$triple.txt"
    echo "   FAIL  the font gate failed, but not on $triple alone"
    status=1
  fi
done <<EOT
$XARCH_TARGETS
EOT

#---------------------------------------------------------------------------
echo
echo "10. the success scene (libs/font/examples/font-scene.c on the pinned font, story 16)"
SUCCESS="$ROOT/suite/tools/shape-success"
SUCCESS_FONT=${SUCCESS_FONT:-$SUCCESS/data/DejaVuSans.ttf}
SUCCESS_SHA256=7da195a74c55bef988d0d48f9508bd5d849425c1770dba5d7bfc6ce9ed848954
declare -A SOK SPLANT
s_ready=1
if [ ! -f "$SUCCESS_FONT" ]; then
  echo "   FAIL  no $SUCCESS_FONT: run suite/tools/shape-success/fetch.sh first"
  status=1; s_ready=0
elif ! printf '%s  %s\n' "$SUCCESS_SHA256" "$SUCCESS_FONT" | sha256sum -c - > /dev/null 2>&1; then
  echo "   FAIL  $SUCCESS_FONT is not the pinned font (its digest differs)"
  status=1; s_ready=0
fi
[ -s "$SUCCESS/expected.txt" ] || { echo "   FAIL  no $SUCCESS/expected.txt"; status=1; s_ready=0; }
# success_run TRIPLE QEMU TAG [TEXT] -> the program's output on stdout, or status 1 (a failed check is a failed run)
success_run() {
  local triple=$1 qemu=$2 tag=$3 text=${4:-AB} out="$B/font-$3-$1"
  bash -c '. "$1"/targets.sh; xarch_run "$2" "$3" "$4" "$5" "$6"' _ "$HERE" "$triple" "$qemu" "$out" "$SUCCESS_FONT" "$text" \
    2>> "$out.err"
}
# The plant flips the last hex digit of the fold in a copy of the output.
success_plant() {
  awk '$1=="font-scene.hash"{d=substr($2,16,1); n=index("0123456789abcdef",d)-1; n=(n%2==0)?n+1:n-1;
    $2=substr($2,1,15) substr("0123456789abcdef",n+1,1)} {print}' "$1"
}
if [ $s_ready -eq 1 ]; then
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' '); cc=$(echo "$cc" | tr -d ' '); qemu=$(echo "$qemu" | tr -d ' ')
    [ -z "$triple" ] && continue
    # shellcheck disable=SC2046
    if FONT_MAIN="$FONT/examples/font-scene.c" font_build "$triple" "$cc" success $(xarch_fp_cflags "$triple"); then
      if success_run "$triple" "$qemu" success > "$B/success-$triple.txt"; then
        SOK[$triple]="$B/success-$triple.txt"
        success_plant "$B/success-$triple.txt" > "$B/success-planted-$triple.txt"
        SPLANT[$triple]="$B/success-planted-$triple.txt"
      else
        echo "   FAIL  $triple: the success scene failed a check of its own (see $B/font-success-$triple.err)"
        status=1
      fi
    else
      echo "   FAIL  $triple: cannot build the success scene (see $B/font-success-$triple.err)"
      status=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT
fi

# success_gate PLANTED_TRIPLE -> 0 if every target printed expected.txt.
success_gate() {
  local planted=$1 rc=0 triple cc qemu desc got
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if [ "$triple" = "$planted" ]; then got=${SPLANT[$triple]:-}; else got=${SOK[$triple]:-}; fi
    if [ -n "$got" ] && cmp -s "$got" "$SUCCESS/expected.txt"; then
      printf "   ok    %-22s %s\n" "$triple" "$(awk '$1=="font-scene.hash"{print $2}' "$got")"
    else
      printf "   FAIL  %-22s %s  (want %s)\n" "$triple" "$( [ -n "$got" ] && awk '$1=="font-scene.hash"{print $2}' "$got")" \
        "$(awk '$1=="font-scene.hash"{print $2}' "$SUCCESS/expected.txt")"
      rc=1
    fi
  done <<EOT2
$XARCH_TARGETS
EOT2
  return $rc
}

if [ $s_ready -eq 1 ]; then
  echo " a. every target prints expected.txt: every hash, route, report entry and the damage"
  success_gate "" || status=1

  # The default text, AB, is not sensitive to x87: its control build prints expected.txt although the
  # build holds x87 arithmetic (the line below counts it).  The scene's doubles (the star, the circle, the
  # rotations) are rounded to 8-bit pixels and 26.6 coordinates, and the test sink's stream for these glyphs does not
  # land near a rounding boundary.  Other glyph pairs do: the stream of the turned glyph differs in the last digits
  # of an outline coordinate.  SENS_TEXTS are such pairs, found by running the control build over a set of pairs.
  # They are run on every target and must agree with x86_64 (a2); the control must differ from x86_64 on at least
  # one of them (b), so that a green a-line for expected.txt is not all the gate has to say about x87.
  SENS_TEXTS="Wq gy Rj"
  for t in $SENS_TEXTS; do
    while IFS='|' read -r triple cc qemu desc; do
      triple=$(echo "$triple" | tr -d ' '); qemu=$(echo "$qemu" | tr -d ' ')
      [ -z "$triple" ] && continue
      f="$B/success-$t-$triple.txt"
      if [ -x "$B/font-success-$triple" ] && success_run "$triple" "$qemu" success "$t" > "$f"; then
        success_plant "$f" > "$f.planted"
      else
        : > "$f"; : > "$f.planted"
      fi
    done <<EOT
$XARCH_TARGETS
EOT
  done
  # text_gate PLANTED_TRIPLE -> 0 if every target prints, for every sensitive text, what x86_64 prints.
  text_gate() {
    local planted=$1 rc=0 triple cc qemu desc t f ref line
    while IFS='|' read -r triple cc qemu desc; do
      triple=$(echo "$triple" | tr -d ' ')
      [ -z "$triple" ] && continue
      line=""; local good=1
      for t in $SENS_TEXTS; do
        ref="$B/success-$t-x86_64-linux-gnu.txt"
        f="$B/success-$t-$triple.txt"
        [ "$triple" = "$planted" ] && f="$f.planted"
        if [ -s "$f" ] && [ -s "$ref" ] && cmp -s "$f" "$ref"; then
          line="$line $t:$(awk '$1=="font-scene.hash"{print $2}' "$f")"
        else
          line="$line $t:DIFFERS"; good=0
        fi
      done
      if [ $good -eq 1 ]; then printf "   ok    %-22s%s\n" "$triple" "$line"
      else printf "   FAIL  %-22s%s\n" "$triple" "$line"; rc=1; fi
    done <<EOT2
$XARCH_TARGETS
EOT2
    return $rc
  }
  echo " a2. every target agrees with x86_64 on the texts that are sensitive to x87 ($SENS_TEXTS)"
  text_gate "" || status=1

  echo " b. the control: x87 excess precision is seen"
  ctl_triple=i686-linux-gnu
  ctl_qemu=$(awk -F'|' -v t="$ctl_triple" '{gsub(/ /,"",$1); gsub(/ /,"",$3)} $1==t{print $3}' <<EOT3
$XARCH_TARGETS
EOT3
)
  # The control replaces the target's own flags: i686 with none, so x87.
  if FONT_MAIN="$FONT/examples/font-scene.c" font_build "$ctl_triple" i686-linux-gnu-gcc ctl -O2; then
    x87_count=$(i686-linux-gnu-objdump -d --no-show-raw-insn "$B"/font-obj-ctl-"$ctl_triple"/*.o 2>/dev/null \
      | grep -cE '\s(fld|fst|fstp|fadd|faddp|fmul|fmulp|fsub|fsubp|fsubr|fsubrp|fdiv|fdivp|fdivr|fdivrp|fxch|fild|fistp|fchs|fabs|fsqrt)[a-z]*\s' || true)
    echo "   |     the control build holds $x87_count x87 instructions"
    if [ "${x87_count:-0}" -eq 0 ]; then
      echo "   FAIL  $ctl_triple -O2: the control build holds no x87 instruction, so it is not a control"
      status=1
    fi
    # The default text: informational.
    success_run "$ctl_triple" "$ctl_qemu" ctl > "$B/success-ctl-AB.txt" || true
    if [ -s "$B/success-ctl-AB.txt" ] && cmp -s "$B/success-ctl-AB.txt" "$SUCCESS/expected.txt"; then
      echo "   |     note: the default text (AB) prints expected.txt under x87, so it cannot be the control"
    fi
    seen=0
    for t in $SENS_TEXTS; do
      success_run "$ctl_triple" "$ctl_qemu" ctl "$t" > "$B/success-ctl-$t.txt" || true
      if [ -s "$B/success-ctl-$t.txt" ] && ! cmp -s "$B/success-ctl-$t.txt" "$B/success-$t-x86_64-linux-gnu.txt"; then
        echo "   ok    $ctl_triple -O2, text $t: prints $(awk '$1=="font-scene.hash"{print $2}' "$B/success-ctl-$t.txt"), not $(awk '$1=="font-scene.hash"{print $2}' "$B/success-$t-x86_64-linux-gnu.txt")"
        seen=$((seen + 1))
      elif [ ! -s "$B/success-ctl-$t.txt" ]; then
        if grep -q '^font-scene:' "$B/font-ctl-$ctl_triple.err"; then
          echo "   ok    $ctl_triple -O2, text $t: the program's own check failed (see $B/font-ctl-$ctl_triple.err)"
          seen=$((seen + 1))
        else
          echo "   FAIL  $ctl_triple -O2, text $t: the control did not run (see $B/font-ctl-$ctl_triple.err)"
          status=1
        fi
      else
        echo "   |     $ctl_triple -O2, text $t: prints what x86_64 prints"
      fi
    done
    if [ $seen -eq 0 ]; then
      echo "   FAIL  $ctl_triple -O2: no text printed anything but x86_64's: the scene cannot see what the flags prevent there"
      status=1
    fi
  else
    echo "   FAIL  $ctl_triple: cannot build the control (see $B/font-ctl-$ctl_triple.err)"
    status=1
  fi

  echo " c. planted: one differing bit on each target in turn must fail the gate, naming it"
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if success_gate "$triple" > "$B/success-gate-planted-$triple.txt" 2>&1; then
      echo "   FAIL  the success gate passed with a bit flipped on $triple: it checks nothing there"
      status=1
    elif grep -q "FAIL  $triple " "$B/success-gate-planted-$triple.txt" \
      && [ "$(grep -c FAIL "$B/success-gate-planted-$triple.txt")" -eq 1 ]; then
      echo "   ok    $triple: caught, and only $triple named"
    else
      sed 's/^/   | /' "$B/success-gate-planted-$triple.txt"
      echo "   FAIL  the success gate failed, but not on $triple alone"
      status=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT

  echo " c2. planted: one differing bit in the sensitive texts' output on each target in turn must fail a2, naming it"
  while IFS='|' read -r triple cc qemu desc; do
    triple=$(echo "$triple" | tr -d ' ')
    [ -z "$triple" ] && continue
    if text_gate "$triple" > "$B/success-text-planted-$triple.txt" 2>&1; then
      echo "   FAIL  the sensitive-text gate passed with a bit flipped on $triple: it checks nothing there"
      status=1
    elif grep -q "FAIL  $triple " "$B/success-text-planted-$triple.txt" \
      && [ "$(grep -c FAIL "$B/success-text-planted-$triple.txt")" -eq 1 ]; then
      echo "   ok    $triple: caught, and only $triple named"
    else
      sed 's/^/   | /' "$B/success-text-planted-$triple.txt"
      echo "   FAIL  the sensitive-text gate failed, but not on $triple alone"
      status=1
    fi
  done <<EOT
$XARCH_TARGETS
EOT
fi

echo
if [ $status -eq 0 ]; then
  echo "shape.sh: PASS"
else
  echo "shape.sh: FAIL"
fi
exit $status

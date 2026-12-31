#!/bin/bash
# The Windows arm of the shape family's cross-target hash gate (CAP-12, AD-17).
# Host side: needs podman and the host's wine.  Run from anywhere.
#
#   suite/tools/xwin/shape.sh [scratch-dir]        (default /tmp/xwin-shape)
#
# It builds suite/tools/xarch/shape-hash-probe.c natively for the reference
# hash, then cross-compiles it with mingw-w64 (-ffp-contract=off) inside
# ghoti-cross-mingw64:deb13 and runs the .exe under wine, through the same
# container and m1-win.sh as the other scripts here.  Exits 0 only when the
# Windows hash equals the native one AND the same probe built with one planted
# differing bit does not (so the comparison can fail).
#
# Since story 16 it also builds the success scene (libs/font/examples/font-scene.c on the pinned font of
# suite/tools/shape-success, fetched by its fetch.sh), whose whole output must be that directory's expected.txt
# under wine, and with one planted differing bit must not.
#
# Since story 14b it also builds font's provider probe (libs/font/tools/scene-hash.c: AD-5 and AD-1 through
# shape-cpu), which must exit 0 under wine (both equalities hold) and print the hash committed in
# libs/font/tests/data/golden/scene.hash, and with its planted bit must not.
#
# It also runs each library's corpus hash; shape-cpu's prints its coverage hash
# and, since story 13b, one hash per render of its fixture set (the goldens of
# tests/corpus/render.hash) and their fold, which must equal the committed ones; and the same for the filter scenes
# (tests/corpus/filter.hash and filter-fast.hash).
#
# The math corpus hash (CAP-1): libs/math/tools/corpus-hash.c with
# every src/elementary/*.c, over libs/math/tests/corpus, must print the hash
# committed in libs/math/tests/corpus/trig.hash under wine, and with one
# planted differing bit it must not; built with -DGMATH_SQRT_PORTABLE it must
# print the same hash (story 4a: every variant of the square root is
# bit-identical), and a planted bit in the hardware square root alone must be
# reported as a variant mismatch.  The sources and the corpus are copied
# into the scratch tree, which is all the container sees.
#
# What a green run means: mingw-w64's x86-64 code for this fixture gives the
# bits the Linux build gives.  It does not mean the same on a Windows machine
# (wine runs the same instructions on the same CPU, so it shows the compiler
# and the C runtime agree, not the hardware); and it is x86-64 Windows only,
# not 32-bit or arm64 Windows.  See README.md.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
W=${1:-/tmp/xwin-shape}

mkdir -p "$W/logs"
if [ -n "${M1_IN_IMAGE:-}" ]; then
  # Inside ghoti-xwin-wine (a host without podman runs it that way, with the tree at
  # /work, the scratch tree at /w and suite/tools at /tools): there is no
  # podman and no native compiler, so the native x86-64 hash of the placeholder
  # fixture is given (xarch/shape.sh prints it in section 2).
  want=${XWIN_NATIVE_HASH:?shape.sh: in the image, XWIN_NATIVE_HASH is the native x86_64 hash of shape-hash-probe.c}
else
  command -v podman >/dev/null || { echo "shape.sh: podman is needed on the host" >&2; exit 2; }
  [ -d /usr/lib/wine ] || { echo "shape.sh: the host needs wine in /usr/lib/wine" >&2; exit 2; }
  ref=$(mktemp -d "$W/ref.XXXXXX") || exit 2
  gcc -O2 -std=gnu17 -Wall -Wextra -Werror -ffp-contract=off "$ROOT/suite/tools/xarch/shape-hash-probe.c" -o "$ref/probe" -lm || exit 2
  want=$("$ref/probe" | awk '/^shape.hash/{print $2}')
  rm -rf "$ref"
fi
[ -n "$want" ] || { echo "shape.sh: the native probe printed no hash" >&2; exit 2; }
echo "native x86_64 hash: $want"

# The math sources, corpus and committed hash, copied beside the scratch tree.
MATH="$ROOT/libs/math"
# math owns the list of its generated corpora; one stable target prepares them all before the tree is copied.
make -s -j1 -C "$MATH" prepare-corpora > "$W/prepare-math-corpora.log" 2>&1 \
  || { echo "shape.sh: math's prepare-corpora failed (see $W/prepare-math-corpora.log)" >&2; exit 2; }
rm -rf "$W/math"
mkdir -p "$W/math/tools" "$W/math/tests" "$W/math/src" "$W/math/gen"
cp -r "$MATH/include" "$W/math/include"
cp -r "$MATH/src/elementary" "$W/math/src/elementary"
cp -r "$MATH/src/decimal" "$W/math/src/decimal" # the probe prints the decimal conversions' hashes too (outside the total)
cp "$MATH/tools/corpus-hash.c" "$W/math/tools/"
cp "$MATH"/tests/*.h "$W/math/tests/" # the probe includes corpus_hash.h and the long_double_*_native.h headers
cp -r "$MATH/tests/corpus" "$W/math/tests/corpus"
make -s -C "$MATH" libver-gen BUILD_DIR="$W/math/gen" > "$W/logs/math-libver.log" 2>&1 || { echo "shape.sh: libver-gen failed (see $W/logs/math-libver.log)" >&2; exit 2; }
math_hash=$(awk '$1=="hash"{print $2}' "$MATH/tests/corpus/trig.hash")
math_count=$(awk '$1=="count"{print $2}' "$MATH/tests/corpus/trig.hash")
[ -n "$math_hash" ] && [ -n "$math_count" ] || { echo "shape.sh: no committed math hash" >&2; exit 2; }
echo "committed math hash: $math_hash over $math_count results"
# The shape-geometry sources, the cutil allocator stand-in and the committed hash.
GEOM="$ROOT/libs/shape-geometry"
rm -rf "$W/geom"
mkdir -p "$W/geom/tools" "$W/geom/gen" "$W/geom/stubs"
cp -r "$GEOM/include" "$W/geom/include"
cp -r "$GEOM/src" "$W/geom/src"
cp "$GEOM/tools/corpus-hash.c" "$W/geom/tools/"
mkdir -p "$W/geom/tests" && cp "$GEOM/tests/grid_probe.h" "$W/geom/tests/"   # the grids the probe prints (tools/corpus-hash.c includes it)
cp -r "$HERE/../xarch/shape-stubs/." "$W/geom/stubs/"
make -s -C "$GEOM" libver-gen BUILD_DIR="$W/geom/gen" > "$W/logs/geom-libver.log" 2>&1 || { echo "shape.sh: libver-gen failed (see $W/logs/geom-libver.log)" >&2; exit 2; }
geom_hash=$(awk '$1=="hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_count=$(awk '$1=="count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
[ -n "$geom_hash" ] && [ -n "$geom_count" ] || { echo "shape.sh: no committed shape-geometry hash" >&2; exit 2; }
echo "committed shape-geometry hash: $geom_hash over $geom_count results"
# Masks, images and patterns story I2: the predicate section's pair, one of its own beside the first.
geom_pred_hash=$(awk '$1=="predicate-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_pred_count=$(awk '$1=="predicate-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
[ -n "$geom_pred_hash" ] && [ -n "$geom_pred_count" ] || { echo "shape.sh: no committed shape-geometry predicate pair" >&2; exit 2; }
# The vertex section's pair (path vertices and the directions at them).
geom_vertex_hash=$(awk '$1=="vertex-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_vertex_count=$(awk '$1=="vertex-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
[ -n "$geom_vertex_hash" ] && [ -n "$geom_vertex_count" ] || { echo "shape.sh: no committed shape-geometry vertex pair" >&2; exit 2; }
# Exact arcs story A1: the arc section's pair, the arc-vertex section's pair and the conic section's pair.
geom_arc_hash=$(awk '$1=="arc-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_arc_count=$(awk '$1=="arc-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_arc_vertex_hash=$(awk '$1=="arc-vertex-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_arc_vertex_count=$(awk '$1=="arc-vertex-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_conic_hash=$(awk '$1=="conic-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_conic_count=$(awk '$1=="conic-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Named primitives story A2: shape-geometry's shapes pair and shape-scene's primitive pair.
geom_shapes_hash=$(awk '$1=="shapes-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_shapes_count=$(awk '$1=="shapes-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
# Clips and the lattice: shape-geometry's clip pair and lattice pair, and shape-scene's pattern pair.
geom_clip_hash=$(awk '$1=="clip-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_clip_count=$(awk '$1=="clip-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_lattice_hash=$(awk '$1=="lattice-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_lattice_count=$(awk '$1=="lattice-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_devbox_hash=$(awk '$1=="devbox-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_devbox_count=$(awk '$1=="devbox-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
SCENE="$ROOT/libs/shape-scene"
prim_hash=$(awk '$1=="primitive-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
prim_count=$(awk '$1=="primitive-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
pattern_hash=$(awk '$1=="pattern-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
pattern_count=$(awk '$1=="pattern-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
clipunion_hash=$(awk '$1=="clipunion-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
clipunion_count=$(awk '$1=="clipunion-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Hatches: the hatch pairs of shape-geometry and shape-scene.
geom_hatch_hash=$(awk '$1=="hatch-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_hatch_count=$(awk '$1=="hatch-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_arcgrid_hash=$(awk '$1=="arc-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_arcgrid_count=$(awk '$1=="arc-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_latgrid_hash=$(awk '$1=="lattice-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_latgrid_count=$(awk '$1=="lattice-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_clipgrid_hash=$(awk '$1=="clip-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_clipgrid_count=$(awk '$1=="clip-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_walkgrid_hash=$(awk '$1=="walk-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_walkgrid_count=$(awk '$1=="walk-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_shapesgrid_hash=$(awk '$1=="shapes-grid-hash"{print $2}' "$GEOM/tests/corpus/geometry.hash")
geom_shapesgrid_count=$(awk '$1=="shapes-grid-count"{print $2}' "$GEOM/tests/corpus/geometry.hash")
[ -n "$geom_arcgrid_hash" ] && [ -n "$geom_arcgrid_count" ] && [ -n "$geom_latgrid_hash" ] && [ -n "$geom_latgrid_count" ] && [ -n "$geom_clipgrid_hash" ] && [ -n "$geom_clipgrid_count" ] || { echo "shape.sh: no committed grid pairs" >&2; exit 2; }
scene_hatch_hash=$(awk '$1=="hatch-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
scene_hatch_count=$(awk '$1=="hatch-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
[ -n "$geom_hatch_hash" ] && [ -n "$geom_hatch_count" ] && [ -n "$scene_hatch_hash" ] && [ -n "$scene_hatch_count" ] || { echo "shape.sh: no committed hatch pair" >&2; exit 2; }
[ -n "$geom_clip_hash" ] && [ -n "$geom_clip_count" ] && [ -n "$geom_lattice_hash" ] && [ -n "$geom_lattice_count" ] && [ -n "$pattern_hash" ] && [ -n "$pattern_count" ] && [ -n "$geom_devbox_hash" ] && [ -n "$geom_devbox_count" ] && [ -n "$clipunion_hash" ] && [ -n "$clipunion_count" ] \
  || { echo "shape.sh: no committed shape-geometry clip or lattice pair, or shape-scene pattern pair" >&2; exit 2; }
[ -n "$geom_shapes_hash" ] && [ -n "$geom_shapes_count" ] && [ -n "$prim_hash" ] && [ -n "$prim_count" ] \
  || { echo "shape.sh: no committed shapes or primitive pair" >&2; exit 2; }
[ -n "$geom_arc_hash" ] && [ -n "$geom_arc_count" ] && [ -n "$geom_arc_vertex_hash" ] && [ -n "$geom_arc_vertex_count" ] \
  && [ -n "$geom_conic_hash" ] && [ -n "$geom_conic_count" ] || { echo "shape.sh: no committed shape-geometry arc, arc-vertex or conic pair" >&2; exit 2; }
# The shape-cpu sources, the fixture set its probe renders and the committed hashes (story 9, and story 13b's
# renders); it is built with shape-scene's, shape-geometry's and math's, and cutil's, color's and image's parts.
CPU="$ROOT/libs/shape-cpu"
rm -rf "$W/cpu"
mkdir -p "$W/cpu/tools" "$W/cpu/gen" "$W/cpu/tests"
cp -r "$CPU/include" "$W/cpu/include"
cp -r "$CPU/src" "$W/cpu/src"
cp "$CPU/tools/corpus-hash.c" "$W/cpu/tools/"
cp "$CPU/tests/render_fixtures.h" "$CPU/tests/corpus/render.hash" "$W/cpu/tests/"
# Strokes story S4c: the dense cells of the exact union step (the probe includes the vectors) and their committed pair.
cp "$CPU/tests/dense_vectors.h" "$CPU/tests/corpus/dense.hash" "$W/cpu/tests/"
cp "$CPU/tests/corpus/render-fast.hash" "$W/cpu/tests/"
# The filter scenes (the filter engine, every primitive, in both spaces, under maps and as backdrop filters) and their committed pairs.
cp "$CPU/tests/filter_fixtures.h" "$CPU/tests/corpus/filter.hash" "$CPU/tests/corpus/filter-fast.hash" "$W/cpu/tests/"
# The fixtures' runs from a font use shape-scene's test glyph provider, at the path shape-scene installs it (story 14a).
rm -rf "$W/scene-testing"
mkdir -p "$W/scene-testing/ghoti.io/shape-scene/testing"
cp "$ROOT/libs/shape-scene/tests/glyph_test_provider.h" "$W/scene-testing/ghoti.io/shape-scene/testing/"
make -s -C "$CPU" libver-gen BUILD_DIR="$W/cpu/gen" > "$W/logs/cpu-libver.log" 2>&1 || { echo "shape.sh: libver-gen failed (see $W/logs/cpu-libver.log)" >&2; exit 2; }
cpu_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/coverage.hash")
cpu_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/coverage.hash")
[ -n "$cpu_hash" ] && [ -n "$cpu_count" ] || { echo "shape.sh: no committed shape-cpu hash" >&2; exit 2; }
echo "committed shape-cpu hash: $cpu_hash over $cpu_count results"
render_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/render.hash")
render_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/render.hash")
[ -n "$render_hash" ] && [ -n "$render_count" ] || { echo "shape.sh: no committed shape-cpu renders" >&2; exit 2; }
echo "committed shape-cpu renders: $render_hash over $render_count"
dense_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/dense.hash")
dense_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/dense.hash")
[ -n "$dense_hash" ] && [ -n "$dense_count" ] || { echo "shape.sh: no committed shape-cpu dense cells" >&2; exit 2; }
echo "committed shape-cpu dense cells: $dense_hash over $dense_count"
# Masks, images and patterns story I3: the fast tiers' renders, a pair of their own.
fast_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/render-fast.hash")
fast_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/render-fast.hash")
[ -n "$fast_hash" ] && [ -n "$fast_count" ] || { echo "shape.sh: no committed shape-cpu fast renders" >&2; exit 2; }
echo "committed shape-cpu fast renders: $fast_hash over $fast_count"
filter_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/filter.hash")
filter_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/filter.hash")
[ -n "$filter_hash" ] && [ -n "$filter_count" ] || { echo "shape.sh: no committed shape-cpu filter renders" >&2; exit 2; }
echo "committed shape-cpu filter renders: $filter_hash over $filter_count"
filter_fast_hash=$(awk '$1=="hash"{print $2}' "$CPU/tests/corpus/filter-fast.hash")
filter_fast_count=$(awk '$1=="count"{print $2}' "$CPU/tests/corpus/filter-fast.hash")
[ -n "$filter_fast_hash" ] && [ -n "$filter_fast_count" ] || { echo "shape.sh: no committed shape-cpu fast filter renders" >&2; exit 2; }
echo "committed shape-cpu fast filter renders: $filter_fast_hash over $filter_fast_count"
# The shape-scene sources and the committed hash (story 10); it is built with shape-geometry's and math's too.
SCENE="$ROOT/libs/shape-scene"
# cutil's real headers, its generated libver_gen.h, allocator.c and atomic.c: the scene's mutex and counts are cutil's.
CUTIL="$ROOT/libs/cutil"
rm -rf "$W/cutil"
mkdir -p "$W/cutil/src" "$W/cutil/gen"
cp -r "$CUTIL/include" "$W/cutil/include"
cp "$CUTIL/src/allocator.c" "$CUTIL/src/atomic.c" "$CUTIL/src/utf.c" "$W/cutil/src/"
make -s -C "$CUTIL" BUILD_DIR="$W/cutil/gen" "$W/cutil/gen/include/ghoti.io/cutil/libver_gen.h" > "$W/logs/cutil-libver.log" 2>&1 || { echo "shape.sh: cutil libver_gen.h failed (see $W/logs/cutil-libver.log)" >&2; exit 2; }
# cutil's other generated header names the types of 4 and 8 bytes, which are these on every target here.
sed 's/FLOAT32/float/; s/FLOAT64/double/' "$CUTIL/src/float.h.template" > "$W/cutil/gen/include/ghoti.io/cutil/float.h" \
  || { echo "shape.sh: cutil float.h failed" >&2; exit 2; }
# color's headers, its generated libver_gen.h and its sources: the scene names its types and calls
# gcol_gamut_identify, and image's description check, which raster.c calls, reads profiles and curves with color.
COLOR="$ROOT/libs/color"
rm -rf "$W/color"
mkdir -p "$W/color/src" "$W/color/gen"
cp -r "$COLOR/include" "$W/color/include"
cp -r "$COLOR/src/." "$W/color/src/"
make -s -C "$COLOR" SKIP_DEP_CHECK=1 BUILD_DIR="$W/color/gen" "$W/color/gen/generated/ghoti.io/color/libver_gen.h" > "$W/logs/color-libver.log" 2>&1 || { echo "shape.sh: color libver-gen failed (see $W/logs/color-libver.log)" >&2; exit 2; }
# image's headers, its generated libver_gen.h, raster.c and what it calls: a target names a raster and the test sink
# stamps one (story 13a).
IMAGE="$ROOT/libs/image"
rm -rf "$W/image"
mkdir -p "$W/image/src" "$W/image/gen"
cp -r "$IMAGE/include" "$W/image/include"
cp "$IMAGE/src/raster/raster.c" "$IMAGE/src/raster/raster_internal.h" "$W/image/src/"
mkdir -p "$W/image/core"
cp "$IMAGE/src/core/"*.h "$W/image/core/"
cp "$IMAGE/src/core/allocator.c" "$IMAGE/src/core/budget.c" "$IMAGE/src/core/color_desc.c" "$IMAGE/src/core/struct_header.c" "$W/image/core/"
make -s -C "$IMAGE" SKIP_DEP_CHECK=1 BUILD_DIR="$W/image/gen" "$W/image/gen/generated/ghoti.io/image/libver_gen.h" > "$W/logs/image-libver.log" 2>&1 || { echo "shape.sh: image libver-gen failed (see $W/logs/image-libver.log)" >&2; exit 2; }
rm -rf "$W/scene"
mkdir -p "$W/scene/tools" "$W/scene/gen" "$W/scene/tests"
cp -r "$SCENE/include" "$W/scene/include"
cp -r "$SCENE/src" "$W/scene/src"
cp "$SCENE/tools/corpus-hash.c" "$W/scene/tools/"
cp "$SCENE/tests/glyph_test_provider.h" "$W/scene/tests/"
make -s -C "$SCENE" libver-gen BUILD_DIR="$W/scene/gen" > "$W/logs/scene-libver.log" 2>&1 || { echo "shape.sh: libver-gen failed (see $W/logs/scene-libver.log)" >&2; exit 2; }
scene_hash=$(awk '$1=="hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
scene_count=$(awk '$1=="count"{print $2}' "$SCENE/tests/corpus/scene.hash")
stroke_hash=$(awk '$1=="stroke-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
stroke_count=$(awk '$1=="stroke-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
plane_hash=$(awk '$1=="plane-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
plane_count=$(awk '$1=="plane-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
placeholder_hash=$(awk '$1=="placeholder-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
placeholder_count=$(awk '$1=="placeholder-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
# Masks, images and patterns stories I1, I2 and M1: the image section's, the image-paint section's and the mask section's pairs.
image_hash=$(awk '$1=="image-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
image_count=$(awk '$1=="image-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
image_paint_hash=$(awk '$1=="image-paint-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
image_paint_count=$(awk '$1=="image-paint-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
mask_hash=$(awk '$1=="mask-hash"{print $2}' "$SCENE/tests/corpus/scene.hash")
mask_count=$(awk '$1=="mask-count"{print $2}' "$SCENE/tests/corpus/scene.hash")
[ -n "$image_hash" ] && [ -n "$image_count" ] && [ -n "$image_paint_hash" ] && [ -n "$image_paint_count" ] && [ -n "$mask_hash" ] && [ -n "$mask_count" ] \
  || { echo "shape.sh: an image or mask pair is missing from the committed shape-scene hash" >&2; exit 2; }
[ -n "$scene_hash" ] && [ -n "$scene_count" ] && [ -n "$stroke_hash" ] && [ -n "$stroke_count" ] && [ -n "$plane_hash" ] && [ -n "$plane_count" ] \
  && [ -n "$placeholder_hash" ] && [ -n "$placeholder_count" ] || { echo "shape.sh: a pair is missing from the committed shape-scene hash" >&2; exit 2; }
echo "committed shape-scene hash: $scene_hash over $scene_count results; strokes $stroke_hash over $stroke_count; planes $plane_hash over $plane_count; placeholders $placeholder_hash over $placeholder_count"
# The font provider's probe (story 14b) also takes cutil's file.c: a blob's destroy frees through it.
cp "$CUTIL/src/file.c" "$CUTIL/src/file_internal.h" "$CUTIL/src/path_internal.h" "$W/cutil/src/"
# The font provider's probe (story 14b): font's sources, its tools/scene-hash.c, the fixtures it renders and the
# committed hash; the headers and generated headers of the dependencies it names and never reaches (compress,
# security, unicode), whose symbols the link drops or stubs.
FONT="$ROOT/libs/font"
rm -rf "$W/font"
mkdir -p "$W/font/tools" "$W/font/fonts" "$W/font/gen"
cp -r "$FONT/include" "$W/font/include"
cp -r "$FONT/src" "$W/font/src"
cp "$FONT/tools/scene-hash.c" "$W/font/tools/"
for f in $(sed -n 's/^\(stroke-\)\{0,1\}fixture \([^ ]*\) .*/\2/p' "$FONT/tests/data/golden/scene.hash" | sort -u); do cp "$FONT/tests/data/fonts/$f" "$W/font/fonts/"; done
cp "$FONT/tests/data/golden/scene.hash" "$W/font/scene.hash"
for lib in font compress security unicode; do
  [ "$lib" = font ] || { rm -rf "$W/$lib"; mkdir -p "$W/$lib"; cp -r "$ROOT/libs/$lib/include" "$W/$lib/include"; }
  make -s -C "$ROOT/libs/$lib" SKIP_DEP_CHECK=1 BUILD_DIR="$W/$lib/gen" "$W/$lib/gen/generated/ghoti.io/$lib/libver_gen.h" > "$W/logs/$lib-libver.log" 2>&1 || { echo "shape.sh: $lib libver_gen.h failed (see $W/logs/$lib-libver.log)" >&2; exit 2; }
done
# color's profile code digests with security's MD5 and font with its SHA-256; both wipe what they leave with secret and core.
mkdir -p "$W/security/src"
cp -r "$ROOT/libs/security/src/md5" "$ROOT/libs/security/src/sha256" "$ROOT/libs/security/src/secret" "$ROOT/libs/security/src/core" "$W/security/src/"
# The success scene (story 16): font's example program, the pinned font and the committed output.
SUCCESS="$ROOT/suite/tools/shape-success"
SUCCESS_FONT=${SUCCESS_FONT:-$SUCCESS/data/DejaVuSans.ttf}
printf '%s  %s\n' 7da195a74c55bef988d0d48f9508bd5d849425c1770dba5d7bfc6ce9ed848954 "$SUCCESS_FONT" | sha256sum -c - > /dev/null 2>&1 \
  || { echo "shape.sh: no pinned font at $SUCCESS_FONT (run suite/tools/shape-success/fetch.sh)" >&2; exit 2; }
mkdir -p "$W/font/examples"
rm -rf "$W/success"
mkdir -p "$W/success"
cp "$FONT/examples/font-scene.c" "$W/font/examples/"
cp "$SUCCESS_FONT" "$W/success/DejaVuSans.ttf"
cp "$SUCCESS/expected.txt" "$W/success/"
font_hash=$(awk '$1=="hash"{print $2}' "$FONT/tests/data/golden/scene.hash")
font_count=$(awk '$1=="count"{print $2}' "$FONT/tests/data/golden/scene.hash")
[ -n "$font_hash" ] && [ -n "$font_count" ] || { echo "shape.sh: no committed font provider hash" >&2; exit 2; }
font_stroke_hash=$(awk '$1=="stroke-hash"{print $2}' "$FONT/tests/data/golden/scene.hash")
font_stroke_count=$(awk '$1=="stroke-count"{print $2}' "$FONT/tests/data/golden/scene.hash")
[ -n "$font_stroke_hash" ] && [ -n "$font_stroke_count" ] || { echo "shape.sh: no committed font stroked-text pair" >&2; exit 2; }
echo "committed font provider hash: $font_hash over $font_count renders; stroked text $font_stroke_hash over $font_stroke_count"
"$HERE/m1-win.sh" "$W" "bash /tools/xwin/shape-win.sh $want $math_hash $math_count $geom_hash $geom_count $cpu_hash $cpu_count $scene_hash $scene_count $render_hash $render_count $font_hash $font_count $stroke_hash $stroke_count $plane_hash $plane_count $placeholder_hash $placeholder_count $dense_hash $dense_count $font_stroke_hash $font_stroke_count $geom_pred_hash $geom_pred_count $fast_hash $fast_count $image_hash $image_count $image_paint_hash $image_paint_count $geom_vertex_hash $geom_vertex_count $mask_hash $mask_count $geom_arc_hash $geom_arc_count $geom_arc_vertex_hash $geom_arc_vertex_count $geom_conic_hash $geom_conic_count $geom_shapes_hash $geom_shapes_count $prim_hash $prim_count $geom_clip_hash $geom_clip_count $geom_lattice_hash $geom_lattice_count $pattern_hash $pattern_count $geom_devbox_hash $geom_devbox_count $clipunion_hash $clipunion_count $geom_hatch_hash $geom_hatch_count $scene_hatch_hash $scene_hatch_count $geom_arcgrid_hash $geom_arcgrid_count $geom_latgrid_hash $geom_latgrid_count $geom_clipgrid_hash $geom_clipgrid_count $geom_walkgrid_hash $geom_walkgrid_count $geom_shapesgrid_hash $geom_shapesgrid_count $filter_hash $filter_count $filter_fast_hash $filter_fast_count"

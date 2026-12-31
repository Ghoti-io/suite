#!/bin/bash
# Runs INSIDE ghoti-cross-mingw64:deb13 (through m1-win.sh, which sources
# m1-env.sh first), with suite/tools at /tools and the scratch tree at /w.
# Argument: the native x86_64 hash.  See shape.sh.
set -u
want=${1:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT}
math_hash=${2:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT}
math_count=${3:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT}
geom_hash=${4:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT}
geom_count=${5:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT CPU_HASH CPU_COUNT}
cpu_hash=${6:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT CPU_HASH CPU_COUNT}
cpu_count=${7:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT CPU_HASH CPU_COUNT}
scene_hash=${8:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT CPU_HASH CPU_COUNT SCENE_HASH SCENE_COUNT}
scene_count=${9:?usage: shape-win.sh NATIVE_HASH MATH_HASH MATH_COUNT GEOM_HASH GEOM_COUNT CPU_HASH CPU_COUNT SCENE_HASH SCENE_COUNT}
render_hash=${10:?usage: shape-win.sh ... SCENE_HASH SCENE_COUNT RENDER_HASH RENDER_COUNT}
render_count=${11:?usage: shape-win.sh ... SCENE_HASH SCENE_COUNT RENDER_HASH RENDER_COUNT}
font_hash=${12:?usage: shape-win.sh ... RENDER_HASH RENDER_COUNT FONT_HASH FONT_COUNT}
font_count=${13:?usage: shape-win.sh ... RENDER_HASH RENDER_COUNT FONT_HASH FONT_COUNT}
stroke_hash=${14:?usage: shape-win.sh ... FONT_HASH FONT_COUNT STROKE_HASH STROKE_COUNT}
stroke_count=${15:?usage: shape-win.sh ... FONT_HASH FONT_COUNT STROKE_HASH STROKE_COUNT}
plane_hash=${16:?usage: shape-win.sh ... STROKE_HASH STROKE_COUNT PLANE_HASH PLANE_COUNT PLACEHOLDER_HASH PLACEHOLDER_COUNT DENSE_HASH DENSE_COUNT FONT_STROKE_HASH FONT_STROKE_COUNT}
plane_count=${17:?usage: as above}
placeholder_hash=${18:?usage: as above}
placeholder_count=${19:?usage: as above}
dense_hash=${20:?usage: as above}
dense_count=${21:?usage: as above}
font_stroke_hash=${22:?usage: as above}
font_stroke_count=${23:?usage: as above}
geom_pred_hash=${24:?usage: as above, GEOM_PRED_HASH GEOM_PRED_COUNT FAST_HASH FAST_COUNT IMAGE_HASH IMAGE_COUNT IMAGE_PAINT_HASH IMAGE_PAINT_COUNT}
geom_pred_count=${25:?usage: as above}
fast_hash=${26:?usage: as above}
fast_count=${27:?usage: as above}
image_hash=${28:?usage: as above}
image_count=${29:?usage: as above}
image_paint_hash=${30:?usage: as above}
image_paint_count=${31:?usage: as above}
geom_vertex_hash=${32:?usage: as above, GEOM_VERTEX_HASH GEOM_VERTEX_COUNT}
geom_vertex_count=${33:?usage: as above}
mask_hash=${34:?usage: as above, MASK_HASH MASK_COUNT}
mask_count=${35:?usage: as above}
geom_arc_hash=${36:?usage: as above, GEOM_ARC_HASH GEOM_ARC_COUNT GEOM_ARC_VERTEX_HASH GEOM_ARC_VERTEX_COUNT GEOM_CONIC_HASH GEOM_CONIC_COUNT}
geom_arc_count=${37:?usage: as above}
geom_arc_vertex_hash=${38:?usage: as above}
geom_arc_vertex_count=${39:?usage: as above}
geom_conic_hash=${40:?usage: as above}
geom_conic_count=${41:?usage: as above}
geom_shapes_hash=${42:?usage: as above, GEOM_SHAPES_HASH GEOM_SHAPES_COUNT PRIMITIVE_HASH PRIMITIVE_COUNT}
geom_shapes_count=${43:?usage: as above}
prim_hash=${44:?usage: as above}
prim_count=${45:?usage: as above}
geom_clip_hash=${46:?usage: as above, GEOM_CLIP_HASH GEOM_CLIP_COUNT GEOM_LATTICE_HASH GEOM_LATTICE_COUNT PATTERN_HASH PATTERN_COUNT}
geom_clip_count=${47:?usage: as above}
geom_lattice_hash=${48:?usage: as above}
geom_lattice_count=${49:?usage: as above}
pattern_hash=${50:?usage: as above}
pattern_count=${51:?usage: as above}
geom_devbox_hash=${52:?usage: as above}
geom_devbox_count=${53:?usage: as above}
clipunion_hash=${54:?usage: as above}
clipunion_count=${55:?usage: as above}
geom_hatch_hash=${56:?usage: as above, GEOM_HATCH_HASH GEOM_HATCH_COUNT}
geom_hatch_count=${57:?usage: as above}
scene_hatch_hash=${58:?usage: as above, SCENE_HATCH_HASH SCENE_HATCH_COUNT}
scene_hatch_count=${59:?usage: as above}
geom_arcgrid_hash=${60:?usage: as above, GEOM_ARC_GRID_HASH GEOM_ARC_GRID_COUNT GEOM_LATTICE_GRID_HASH GEOM_LATTICE_GRID_COUNT GEOM_CLIP_GRID_HASH GEOM_CLIP_GRID_COUNT}
geom_arcgrid_count=${61:?usage: as above}
geom_latgrid_hash=${62:?usage: as above}
geom_latgrid_count=${63:?usage: as above}
geom_clipgrid_hash=${64:?usage: as above}
geom_clipgrid_count=${65:?usage: as above}
geom_walkgrid_hash=${66:?usage: as above, GEOM_WALK_GRID_HASH GEOM_WALK_GRID_COUNT GEOM_SHAPES_GRID_HASH GEOM_SHAPES_GRID_COUNT}
geom_walkgrid_count=${67:?usage: as above}
geom_shapesgrid_hash=${68:?usage: as above}
geom_shapesgrid_count=${69:?usage: as above}
filter_hash=${70:?usage: as above, FILTER_HASH FILTER_COUNT FILTER_FAST_HASH FILTER_FAST_COUNT}
filter_count=${71:?usage: as above}
filter_fast_hash=${72:?usage: as above}
filter_fast_count=${73:?usage: as above}
geom_want="$geom_hash $geom_count $geom_pred_hash $geom_pred_count $geom_vertex_hash $geom_vertex_count $geom_arc_hash $geom_arc_count $geom_arc_vertex_hash $geom_arc_vertex_count $geom_conic_hash $geom_conic_count $geom_shapes_hash $geom_shapes_count $geom_clip_hash $geom_clip_count $geom_lattice_hash $geom_lattice_count $geom_devbox_hash $geom_devbox_count $geom_hatch_hash $geom_hatch_count $geom_arcgrid_hash $geom_arcgrid_count $geom_latgrid_hash $geom_latgrid_count $geom_clipgrid_hash $geom_clipgrid_count $geom_walkgrid_hash $geom_walkgrid_count $geom_shapesgrid_hash $geom_shapesgrid_count"
P=/tools/xarch/shape-hash-probe.c
cd /w || exit 2

x86_64-w64-mingw32-gcc -O2 -std=gnu17 -Wall -Wextra -Werror -ffp-contract=off "$P" -o shape-probe.exe -lm || { echo "shape-win: the probe did not build" >&2; exit 2; }
x86_64-w64-mingw32-gcc -O2 -std=gnu17 -Wall -Wextra -Werror -ffp-contract=off -DSHAPE_PLANT_BIT "$P" -o shape-plant.exe -lm || { echo "shape-win: the planted probe did not build" >&2; exit 2; }
file shape-probe.exe | cut -c1-100

got=$(./shape-probe.exe 2>/dev/null | tr -d '\r' | awk '/^shape.hash/{print $2}')
planted=$(./shape-plant.exe 2>/dev/null | tr -d '\r' | awk '/^shape.hash/{print $2}')
echo "windows (wine) hash: ${got:-none}   planted: ${planted:-none}   native: $want"

rc=0
if [ -n "$got" ] && [ "$got" = "$want" ]; then
  echo "   ok    win64 prints the native hash"
else
  echo "   FAIL  win64 does not print the native hash"; rc=1
fi
if [ -n "$planted" ] && [ "$planted" != "$want" ]; then
  echo "   ok    planted: one differing bit on win64 is not the native hash, so the gate can fail"
else
  echo "   FAIL  planted: the win64 probe with a flipped bit still matches (or did not run)"; rc=1
fi

# The math corpus hash: the committed value, and a planted bit that must differ.
M=/w/math
MF="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -DGMATH_STATIC -I$M/include -I$M/gen/generated"
x86_64-w64-mingw32-gcc $MF "$M/tools/corpus-hash.c" "$M"/src/elementary/*.c "$M"/src/decimal/*.c -o math-probe.exe -lm || { echo "shape-win: the math probe did not build" >&2; exit 2; }
x86_64-w64-mingw32-gcc $MF -DGMATH_PLANT_BIT "$M/tools/corpus-hash.c" "$M"/src/elementary/*.c "$M"/src/decimal/*.c -o math-plant.exe -lm || { echo "shape-win: the planted math probe did not build" >&2; exit 2; }
mgot=$(./math-probe.exe math/tests/corpus 2>/dev/null | tr -d '\r' | awk '/^math.trig.hash/{h=$2} /^math.trig.count/{c=$2} END{if (h != "") print h, c}')
mplant=$(./math-plant.exe math/tests/corpus 2>/dev/null | tr -d '\r' | awk '/^math.trig.hash/{h=$2} /^math.trig.count/{c=$2} END{if (h != "") print h, c}')
echo "windows (wine) math hash: ${mgot:-none}   planted: ${mplant:-none}   committed: $math_hash $math_count"
if [ -n "$mgot" ] && [ "$mgot" = "$math_hash $math_count" ]; then
  echo "   ok    win64 prints the committed math corpus hash"
else
  echo "   FAIL  win64 does not print the committed math corpus hash"; rc=1
fi
if [ -n "$mplant" ] && [ "$mplant" != "$math_hash $math_count" ]; then
  echo "   ok    planted: one differing bit in a math result on win64 is not the committed hash"
else
  echo "   FAIL  planted: the win64 math probe with a flipped bit still matches (or did not run)"; rc=1
fi
# The portable square root (story 4a, AD-17): the same sources built with -DGMATH_SQRT_PORTABLE must print the
# same hash, and the probe, which runs both square roots over the corpus, must report a planted variant mismatch.
x86_64-w64-mingw32-gcc $MF -DGMATH_SQRT_PORTABLE "$M/tools/corpus-hash.c" "$M"/src/elementary/*.c "$M"/src/decimal/*.c -o math-port.exe -lm || { echo "shape-win: the portable math probe did not build" >&2; exit 2; }
x86_64-w64-mingw32-gcc $MF -DGMATH_PLANT_VARIANT "$M/tools/corpus-hash.c" "$M"/src/elementary/*.c "$M"/src/decimal/*.c -o math-varplant.exe -lm || { echo "shape-win: the variant-planted math probe did not build" >&2; exit 2; }
mport=$(./math-port.exe math/tests/corpus 2>/dev/null | tr -d '\r' | awk '/^math.trig.hash/{h=$2} /^math.trig.count/{c=$2} END{if (h != "") print h, c}')
echo "windows (wine) math hash, portable square root: ${mport:-none}"
if [ -n "$mport" ] && [ "$mport" = "$math_hash $math_count" ]; then
  echo "   ok    win64 prints the committed math corpus hash with the portable square root"
else
  echo "   FAIL  win64 does not print the committed math corpus hash with the portable square root"; rc=1
fi
./math-probe.exe math/tests/corpus 2>/dev/null | tr -d '\r' | awk '/^math.sqrt_hardware.available/{print "   hardware square root instruction on win64: " ($2 == 1 ? "used" : "absent")}'
if ./math-varplant.exe math/tests/corpus 2>/dev/null | tr -d '\r' | grep -q '^math.variants.mismatch  sqrt_hardware'; then
  echo "   ok    planted: one bit off in the hardware square root alone is reported as a variant mismatch"
else
  echo "   FAIL  planted: the variant mismatch was not reported on win64"; rc=1
fi
# The shape-geometry hash (CAP-2, CAP-13): the committed value, and a planted bit that must differ.
G=/w/geom
GF="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -DGSHGEOM_BUILD -DGMATH_STATIC -I$G/include -I$G/gen/generated -I$M/include -I$M/gen/generated -I$G/stubs"
x86_64-w64-mingw32-gcc $GF "$G/tools/corpus-hash.c" $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$G/stubs/cutil-allocator-stub.c" -o geom-probe.exe || { echo "shape-win: the shape-geometry probe did not build" >&2; exit 2; }
x86_64-w64-mingw32-gcc $GF -DSHAPE_GEOM_PLANT_BIT "$G/tools/corpus-hash.c" $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$G/stubs/cutil-allocator-stub.c" -o geom-plant.exe || { echo "shape-win: the planted shape-geometry probe did not build" >&2; exit 2; }
ggot=$(./geom-probe.exe 2>/dev/null | tr -d '\r' | awk '/^shape-geometry.hash/{h=$2} /^shape-geometry.count/{c=$2} /^shape-geometry.predicate-hash/{ph=$2} /^shape-geometry.predicate-count/{pc=$2} /^shape-geometry.vertex-hash/{vh=$2} /^shape-geometry.vertex-count/{vc=$2} /^shape-geometry.arc-hash/{ah=$2} /^shape-geometry.arc-count/{ac=$2} /^shape-geometry.arc-vertex-hash/{wh=$2} /^shape-geometry.arc-vertex-count/{wc=$2} /^shape-geometry.conic-hash/{kh=$2} /^shape-geometry.conic-count/{kc=$2} /^shape-geometry.shapes-hash/{sh=$2} /^shape-geometry.shapes-count/{sc=$2} /^shape-geometry.clip-hash/{lh=$2} /^shape-geometry.clip-count/{lc=$2} /^shape-geometry.lattice-hash/{th=$2} /^shape-geometry.lattice-count/{tc=$2} /^shape-geometry.devbox-hash/{dh=$2} /^shape-geometry.devbox-count/{dc=$2} /^shape-geometry.hatch-hash/{xh=$2} /^shape-geometry.hatch-count/{xc=$2} /^shape-geometry.arc-grid-hash/{gah=$2} /^shape-geometry.arc-grid-count/{gac=$2} /^shape-geometry.lattice-grid-hash/{glh=$2} /^shape-geometry.lattice-grid-count/{glc=$2} /^shape-geometry.clip-grid-hash/{gch=$2} /^shape-geometry.clip-grid-count/{gcc=$2} /^shape-geometry.walk-grid-hash/{gwh=$2} /^shape-geometry.walk-grid-count/{gwc=$2} /^shape-geometry.shapes-grid-hash/{gsh=$2} /^shape-geometry.shapes-grid-count/{gsc=$2} END{if (h != "" && ph != "" && vh != "" && ah != "" && wh != "" && kh != "" && sh != "" && lh != "" && th != "" && dh != "" && xh != "" && gah != "" && glh != "" && gch != "" && gwh != "" && gsh != "") print h, c, ph, pc, vh, vc, ah, ac, wh, wc, kh, kc, sh, sc, lh, lc, th, tc, dh, dc, xh, xc, gah, gac, glh, glc, gch, gcc, gwh, gwc, gsh, gsc}')
gplant=$(./geom-plant.exe 2>/dev/null | tr -d '\r' | awk '/^shape-geometry.hash/{h=$2} /^shape-geometry.count/{c=$2} /^shape-geometry.predicate-hash/{ph=$2} /^shape-geometry.predicate-count/{pc=$2} /^shape-geometry.vertex-hash/{vh=$2} /^shape-geometry.vertex-count/{vc=$2} /^shape-geometry.arc-hash/{ah=$2} /^shape-geometry.arc-count/{ac=$2} /^shape-geometry.arc-vertex-hash/{wh=$2} /^shape-geometry.arc-vertex-count/{wc=$2} /^shape-geometry.conic-hash/{kh=$2} /^shape-geometry.conic-count/{kc=$2} /^shape-geometry.shapes-hash/{sh=$2} /^shape-geometry.shapes-count/{sc=$2} /^shape-geometry.clip-hash/{lh=$2} /^shape-geometry.clip-count/{lc=$2} /^shape-geometry.lattice-hash/{th=$2} /^shape-geometry.lattice-count/{tc=$2} /^shape-geometry.devbox-hash/{dh=$2} /^shape-geometry.devbox-count/{dc=$2} /^shape-geometry.hatch-hash/{xh=$2} /^shape-geometry.hatch-count/{xc=$2} /^shape-geometry.arc-grid-hash/{gah=$2} /^shape-geometry.arc-grid-count/{gac=$2} /^shape-geometry.lattice-grid-hash/{glh=$2} /^shape-geometry.lattice-grid-count/{glc=$2} /^shape-geometry.clip-grid-hash/{gch=$2} /^shape-geometry.clip-grid-count/{gcc=$2} /^shape-geometry.walk-grid-hash/{gwh=$2} /^shape-geometry.walk-grid-count/{gwc=$2} /^shape-geometry.shapes-grid-hash/{gsh=$2} /^shape-geometry.shapes-grid-count/{gsc=$2} END{if (h != "" && ph != "" && vh != "" && ah != "" && wh != "" && kh != "" && sh != "" && lh != "" && th != "" && dh != "" && xh != "" && gah != "" && glh != "" && gch != "" && gwh != "" && gsh != "") print h, c, ph, pc, vh, vc, ah, ac, wh, wc, kh, kc, sh, sc, lh, lc, th, tc, dh, dc, xh, xc, gah, gac, glh, glc, gch, gcc, gwh, gwc, gsh, gsc}')
echo "windows (wine) shape-geometry hash: ${ggot:-none}   planted: ${gplant:-none}   committed: $geom_want"
if [ -n "$ggot" ] && [ "$ggot" = "$geom_want" ]; then
  echo "   ok    win64 prints the committed shape-geometry hash"
else
  echo "   FAIL  win64 does not print the committed shape-geometry hash"; rc=1
fi
if [ -n "$gplant" ] && [ "$gplant" != "$geom_want" ]; then
  echo "   ok    planted: one differing bit in a shape-geometry result on win64 is not the committed hash"
else
  echo "   FAIL  planted: the win64 shape-geometry probe with a flipped bit still matches (or did not run)"; rc=1
fi
# The shape-scene resource and list hash (CAP-13, CAP-16): the committed value, and a planted bit that must differ.
N=/w/scene
C=/w/cutil
K=/w/color
I=/w/image
S=/w/security
# MD5 for color's profile code, SHA-256 for font's key, and the clears both end with.
SS="$S/src/md5/md5.c $S/src/sha256/sha256.c $S/src/secret/secret.c $S/src/core/stack_clear.c $S/src/core/registers.c $S/src/core/registers_x86.c"
NF="-std=c17 -O2 -pedantic-errors -Wall -Wextra -Werror -ffp-contract=off -DGSHSCENE_BUILD -DGSHGEOM_BUILD -DGMATH_STATIC -DGHOTIIO_CUTIL_STATIC -DGCOL_BUILD -DGSEC_BUILD -DGIMG_BUILD -I$N/include -I$N/gen/generated -I$G/include -I$G/gen/generated -I$M/include -I$M/gen/generated -I$C/include -I$C/gen/include -I$K/include -I$K/gen/generated -I$S/include -I$S/gen/generated -I$I/include -I$I/gen/generated"
x86_64-w64-mingw32-gcc $NF "$N/tools/corpus-hash.c" $(find "$N/src" -name '*.c' | sort) $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$C/src/allocator.c" "$C/src/atomic.c" "$C/src/utf.c" $(find "$K/src" -name '*.c' | sort) $SS "$I/src/raster.c" "$I/core/allocator.c" "$I/core/budget.c" "$I/core/color_desc.c" "$I/core/struct_header.c" -o scene-probe.exe || { echo "shape-win: the shape-scene probe did not build" >&2; exit 2; }
x86_64-w64-mingw32-gcc $NF -DSHAPE_SCENE_PLANT_BIT "$N/tools/corpus-hash.c" $(find "$N/src" -name '*.c' | sort) $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$C/src/allocator.c" "$C/src/atomic.c" "$C/src/utf.c" $(find "$K/src" -name '*.c' | sort) $SS "$I/src/raster.c" "$I/core/allocator.c" "$I/core/budget.c" "$I/core/color_desc.c" "$I/core/struct_header.c" -o scene-plant.exe || { echo "shape-win: the planted shape-scene probe did not build" >&2; exit 2; }
# Strokes story S1: the stroke section's pair is compared with the first.
# Color-paint story P4 and the placeholder section: the plane's and the placeholders' pairs are read too.
spick='$1=="shape-scene.hash"{h=$2} $1=="shape-scene.count"{c=$2} $1=="shape-scene.stroke-hash"{sh=$2} $1=="shape-scene.stroke-count"{sc=$2} $1=="shape-scene.plane-hash"{ph=$2} $1=="shape-scene.plane-count"{pc=$2} $1=="shape-scene.placeholder-hash"{kh=$2} $1=="shape-scene.placeholder-count"{kc=$2} $1=="shape-scene.image-hash"{ih=$2} $1=="shape-scene.image-count"{ic=$2} $1=="shape-scene.image-paint-hash"{mh=$2} $1=="shape-scene.image-paint-count"{mc=$2} $1=="shape-scene.mask-hash"{xh=$2} $1=="shape-scene.mask-count"{xc=$2} $1=="shape-scene.primitive-hash"{rh=$2} $1=="shape-scene.primitive-count"{rc=$2} $1=="shape-scene.pattern-hash"{nh=$2} $1=="shape-scene.pattern-count"{nc=$2} $1=="shape-scene.clipunion-hash"{uh=$2} $1=="shape-scene.clipunion-count"{uc=$2} $1=="shape-scene.hatch-hash"{yh=$2} $1=="shape-scene.hatch-count"{yc=$2} END{if (h != "" && sh != "" && ph != "" && kh != "" && ih != "" && mh != "" && xh != "" && rh != "" && nh != "" && uh != "" && yh != "") print h, c, sh, sc, ph, pc, kh, kc, ih, ic, mh, mc, xh, xc, rh, rc, nh, nc, uh, uc, yh, yc}'
swant="$scene_hash $scene_count $stroke_hash $stroke_count $plane_hash $plane_count $placeholder_hash $placeholder_count $image_hash $image_count $image_paint_hash $image_paint_count $mask_hash $mask_count $prim_hash $prim_count $pattern_hash $pattern_count $clipunion_hash $clipunion_count $scene_hatch_hash $scene_hatch_count"
sgot=$(./scene-probe.exe 2>/dev/null | tr -d '\r' | awk "$spick")
splant=$(./scene-plant.exe 2>/dev/null | tr -d '\r' | awk "$spick")
echo "windows (wine) shape-scene hash: ${sgot:-none}   planted: ${splant:-none}   committed: $swant"
if [ -n "$sgot" ] && [ "$sgot" = "$swant" ]; then
  echo "   ok    win64 prints the committed shape-scene hash"
else
  echo "   FAIL  win64 does not print the committed shape-scene hash"; rc=1
fi
if [ -n "$splant" ] && [ "$splant" != "$swant" ]; then
  echo "   ok    planted: one differing bit in a shape-scene result on win64 is not the committed hash"
else
  echo "   FAIL  planted: the win64 shape-scene probe with a flipped bit still matches (or did not run)"; rc=1
fi
# The shape-cpu hashes (CAP-6, CAP-13, story 13b): the coverage part and the sink's renders of the fixture set, the
# committed values, and a planted bit that must differ.  Built as the scene's probe is, with shape-cpu's sources too.
U=/w/cpu
UF="$NF -DGSHCPU_BUILD -I$U/include -I$U/gen/generated -I/w/scene-testing"
# shellcheck disable=SC2086
x86_64-w64-mingw32-gcc $UF "$U/tools/corpus-hash.c" $(find "$U/src" -name '*.c' | sort) $(find "$N/src" -name '*.c' | sort) $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$C/src/allocator.c" "$C/src/atomic.c" "$C/src/utf.c" $(find "$K/src" -name '*.c' | sort) $SS "$I/src/raster.c" "$I/core/allocator.c" "$I/core/budget.c" "$I/core/color_desc.c" "$I/core/struct_header.c" -o cpu-probe.exe || { echo "shape-win: the shape-cpu probe did not build" >&2; exit 2; }
# shellcheck disable=SC2086
x86_64-w64-mingw32-gcc $UF -DSHAPE_CPU_PLANT_BIT "$U/tools/corpus-hash.c" $(find "$U/src" -name '*.c' | sort) $(find "$N/src" -name '*.c' | sort) $(find "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$C/src/allocator.c" "$C/src/atomic.c" "$C/src/utf.c" $(find "$K/src" -name '*.c' | sort) $SS "$I/src/raster.c" "$I/core/allocator.c" "$I/core/budget.c" "$I/core/color_desc.c" "$I/core/struct_header.c" -o cpu-plant.exe || { echo "shape-win: the planted shape-cpu probe did not build" >&2; exit 2; }
./cpu-probe.exe 2>/dev/null | tr -d '\r' > cpu-probe.txt
cwant="$cpu_hash $cpu_count $render_hash $render_count $dense_hash $dense_count $fast_hash $fast_count $filter_hash $filter_count $filter_fast_hash $filter_fast_count"
cpick='/^shape-cpu.hash/{h=$2} /^shape-cpu.count/{c=$2} /^shape-cpu.render-hash/{rh=$2} /^shape-cpu.render-count/{rc=$2} /^shape-cpu.dense-hash/{dh=$2} /^shape-cpu.dense-count/{dc=$2} /^shape-cpu.render-fast-hash/{fh=$2} /^shape-cpu.render-fast-count/{fc=$2} /^shape-cpu.filter-hash/{lh=$2} /^shape-cpu.filter-count/{lc=$2} /^shape-cpu.filter-fast-hash/{xh=$2} /^shape-cpu.filter-fast-count/{xc=$2} END{if (h != "" && rh != "" && dh != "" && fh != "" && lh != "" && xh != "") print h, c, rh, rc, dh, dc, fh, fc, lh, lc, xh, xc}'
cgot=$(awk "$cpick" cpu-probe.txt)
cplant=$(./cpu-plant.exe 2>/dev/null | tr -d '\r' | awk "$cpick")
echo "windows (wine) shape-cpu hashes: ${cgot:-none}   planted: ${cplant:-none}   committed: $cwant"
if [ -n "$cgot" ] && [ "$cgot" = "$cwant" ]; then
  echo "   ok    win64 prints the committed shape-cpu coverage hash, renders, dense cells and filter scenes"
else
  echo "   FAIL  win64 does not print the committed shape-cpu hashes"; rc=1
  awk '$1=="shape-cpu.render"{print $2, $3, $4}' cpu-probe.txt > cpu-renders.txt
  awk '$1=="render"{print $2, $3, $4}' "$U/tests/render.hash" | diff - cpu-renders.txt | sed -n 's/^> /   |   differs: /p'
  for tier in filter filter-fast; do
    awk -v t="shape-cpu.$tier" '$1==t{print $2, $3, $4}' cpu-probe.txt > "cpu-$tier.txt"
    awk '$1=="render"{print $2, $3, $4}' "$U/tests/$tier.hash" | diff - "cpu-$tier.txt" | sed -n "s/^> /   |   $tier differs: /p"
  done
fi
if [ -n "$cplant" ] && [ "$cplant" != "$cwant" ]; then
  echo "   ok    planted: one differing bit in a shape-cpu result on win64 is not the committed hash"
  # the one planted build flips a bit in each part (coverage, renders, dense, fast renders, filter scenes, fast filter scenes): each part's own
  # value must have moved, or the probe does not read that part
  for field in 1 3 5 7 9 11; do
    if [ "$(echo "$cplant" | cut -d' ' -f$field)" = "$(echo "$cwant" | cut -d' ' -f$field)" ]; then
      echo "   FAIL  planted: the win64 planted bit left field $field of the shape-cpu line as committed"; rc=1
    fi
  done
else
  echo "   FAIL  planted: the win64 shape-cpu probe with a flipped bit still matches (or did not run)"; rc=1
fi
# The font provider's probe (story 14b; AD-5, AD-1): every source of font with shape-cpu's, shape-scene's,
# shape-geometry's and math's and the parts of cutil, color and image above.  font's other dependencies are never
# reached: unreached sections are dropped (--gc-sections) and a symbol still named gets a stub that aborts.  font's
# sources are built with -w (their warnings are its make test's business; this gate's is the bits).
F=/w/font
FF="-std=c17 -O2 -w -ffp-contract=off -ffunction-sections -fdata-sections -DGFNT_BUILD -DGSHCPU_BUILD -DGSHSCENE_BUILD -DGSHGEOM_BUILD -DGMATH_STATIC -DGHOTIIO_CUTIL_STATIC -DGCOL_BUILD -DGSEC_BUILD -DGIMG_BUILD -DGCOMP_STATIC -DGSEC_STATIC -DGUNI_STATIC -I$F/include -I$F/gen/generated -I/w/compress/include -I/w/compress/gen/generated -I/w/security/include -I/w/security/gen/generated -I/w/unicode/include -I/w/unicode/gen/generated -I$U/include -I$U/gen/generated -I$N/include -I$N/gen/generated -I$G/include -I$G/gen/generated -I$M/include -I$M/gen/generated -I$C/include -I$C/gen/include -I$K/include -I$K/gen/generated -I$S/include -I$S/gen/generated -I$I/include -I$I/gen/generated"
rm -rf font-obj
mkdir -p font-obj
for src in "$F/tools/scene-hash.c" $(find "$F/src" "$U/src" "$N/src" "$G/src" -name '*.c' | sort) "$M"/src/elementary/*.c "$C/src/allocator.c" "$C/src/atomic.c" "$C/src/utf.c" "$C/src/file.c" $(find "$K/src" -name '*.c' | sort) $SS "$I/src/raster.c" "$I/core/allocator.c" "$I/core/budget.c" "$I/core/color_desc.c" "$I/core/struct_header.c"; do
  # shellcheck disable=SC2086
  x86_64-w64-mingw32-gcc $FF -c "$src" -o "font-obj/$(echo "$src" | tr / _).o" || { echo "shape-win: the font probe did not build ($src)" >&2; exit 2; }
done
printf '#include <stdio.h>\n#include <stdlib.h>\n' > font-stubs.c
if ! x86_64-w64-mingw32-gcc -Wl,--gc-sections font-obj/*.o -o font-probe.exe 2> font-link.txt; then
  sed -n "s/.*undefined reference to \`\([A-Za-z0-9_]*\)'.*/\1/p" font-link.txt | sort -u > font-undefined.txt
  [ -s font-undefined.txt ] || { cat font-link.txt >&2; echo "shape-win: the font probe did not link" >&2; exit 2; }
  # A stub that is reached says which, then aborts.
  awk '{printf "void %s(void);\nvoid %s(void) { fputs(\"stub reached: %s\\n\", stderr); abort(); }\n", $1, $1, $1}' font-undefined.txt >> font-stubs.c
  x86_64-w64-mingw32-gcc -w -c font-stubs.c -o font-obj/stubs.o && x86_64-w64-mingw32-gcc -Wl,--gc-sections font-obj/*.o -o font-probe.exe \
    || { echo "shape-win: the font probe did not link with its stubs" >&2; exit 2; }
  echo "   |     $(wc -l < font-undefined.txt) symbols the font probe never reaches are stubbed (abort)"
fi
# Strokes story S5: the stroked-text pair is read too, and every fixture line of both pairs.
fwant="$font_hash $font_count $font_stroke_hash $font_stroke_count"
fpick='/^font-scene.hash/{h=$2} /^font-scene.count/{c=$2} /^font-scene.stroke-hash/{sh=$2} /^font-scene.stroke-count/{sc=$2} END{if (h != "" && sh != "") print h, c, sh, sc}'
./font-probe.exe font/fonts 2> font-probe.err | tr -d '\r' > font-probe.txt
frc=${PIPESTATUS[0]}
fgot=$(awk "$fpick" font-probe.txt)
fplant=$(FONT_SCENE_PLANT=1 ./font-probe.exe font/fonts 2>/dev/null | tr -d '\r' | awk "$fpick")
awk '$1=="font-scene.fixture"{print "fixture", $2, $3} $1=="font-scene.stroke-fixture"{print "stroke-fixture", $2, $3}' font-probe.txt | sort > font-lines.txt
awk '$1=="fixture" || $1=="stroke-fixture"{print $1, $2, $3}' font/scene.hash | sort > font-lines-want.txt
echo "windows (wine) font provider hash: ${fgot:-none} (exit $frc)   planted: ${fplant:-none}   committed: $fwant"
if [ "$frc" -eq 0 ] && [ -n "$fgot" ] && [ "$fgot" = "$fwant" ]; then
  echo "   ok    win64 prints the committed font provider hash, with AD-5 and AD-1 holding"
else
  echo "   FAIL  win64 does not print the committed font provider hash (or an equality failed)"; rc=1
  diff font-lines-want.txt font-lines.txt | sed -n 's/^> /   |   differs: /p'
  grep '^font-scene.FAIL' font-probe.txt | sed 's/^/   |   /'
  tr -d '\r' < font-probe.err | grep 'stub reached' | sort -u | sed 's/^/   |   /'
fi
if diff -q font-lines-want.txt font-lines.txt > /dev/null && [ -s font-lines-want.txt ]; then
  echo "   ok    win64 prints every committed font fixture line ($(wc -l < font-lines-want.txt), renders and stroked text)"
else
  echo "   FAIL  win64 does not print every committed font fixture line"; rc=1
  diff font-lines-want.txt font-lines.txt | sed -n 's/^> /   |   differs: /p'
fi
if [ -n "$fplant" ] && [ "$fplant" != "$fwant" ]; then
  echo "   ok    planted: one differing bit in the font probe on win64 is not the committed hash"
else
  echo "   FAIL  planted: the win64 font probe with a flipped bit still matches (or did not run)"; rc=1
fi
# The success scene (story 16): font's example program with the objects above (all but the probe's main), on the
# pinned font; its whole output must be expected.txt, and a copy with one bit of its fold flipped must not be.
x86_64-w64-mingw32-gcc $FF -c "$F/examples/font-scene.c" -o success-main.o || { echo "shape-win: the success scene did not build" >&2; exit 2; }
probe_obj="font-obj/$(echo "$F/tools/scene-hash.c" | tr / _).o"
sobjs=$(ls font-obj/*.o | grep -v -e "^$probe_obj\$" -e '^font-obj/stubs.o$')
printf '#include <stdio.h>\n#include <stdlib.h>\n' > success-stubs.c
# shellcheck disable=SC2086
if ! x86_64-w64-mingw32-gcc -Wl,--gc-sections $sobjs success-main.o -o font-scene.exe 2> success-link.txt; then
  sed -n "s/.*undefined reference to \`\([A-Za-z0-9_]*\)'.*/\1/p" success-link.txt | sort -u > success-undefined.txt
  [ -s success-undefined.txt ] || { cat success-link.txt >&2; echo "shape-win: the success scene did not link" >&2; exit 2; }
  awk '{printf "void %s(void);\nvoid %s(void) { fputs(\"stub reached: %s\\n\", stderr); abort(); }\n", $1, $1, $1}' success-undefined.txt >> success-stubs.c
  # shellcheck disable=SC2086
  x86_64-w64-mingw32-gcc -w -c success-stubs.c -o success-stubs.o && x86_64-w64-mingw32-gcc -Wl,--gc-sections $sobjs success-main.o success-stubs.o -o font-scene.exe \
    || { echo "shape-win: the success scene did not link with its stubs" >&2; exit 2; }
  echo "   |     $(wc -l < success-undefined.txt) symbols the success scene never reaches are stubbed (abort)"
fi
./font-scene.exe success/DejaVuSans.ttf AB 2> success.err | tr -d '\r' > success.txt
src=${PIPESTATUS[0]}
awk '$1=="font-scene.hash"{d=substr($2,16,1); n=index("0123456789abcdef",d)-1; n=(n%2==0)?n+1:n-1;
  $2=substr($2,1,15) substr("0123456789abcdef",n+1,1)} {print}' success.txt > success-planted.txt
echo "windows (wine) success scene: $(awk '$1=="font-scene.hash"{print $2}' success.txt) (exit $src)   committed: $(awk '$1=="font-scene.hash"{print $2}' success/expected.txt)"
if [ "$src" -eq 0 ] && cmp -s success.txt success/expected.txt; then
  echo "   ok    win64 prints the success scene's expected.txt"
else
  echo "   FAIL  win64 does not print the success scene's expected.txt (or a check of its own failed)"; rc=1
  diff success/expected.txt success.txt | sed 's/^/   |   /'
  tr -d '\r' < success.err | sed 's/^/   |   /'
fi
if cmp -s success-planted.txt success/expected.txt; then
  echo "   FAIL  planted: the success scene with a flipped bit still matches"; rc=1
else
  echo "   ok    planted: one differing bit in the success scene's output is not expected.txt"
fi
[ $rc -eq 0 ] && echo "shape-win: PASS" || echo "shape-win: FAIL"
exit $rc

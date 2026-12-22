#!/usr/bin/env bash
# math's rounding-mode readers (libs/math/src/elementary/nearby_mode.h) on every
# processor that has one: each against fesetround and the arithmetic, under
# qemu, with wrong codes planted, by libs/math/tools/check-rounding-mode.sh.
# Processors without a reader must be refused by the compiler.
#
# Run in ghoti-xarch-arm-riscv:sid-gcc16 (Containerfile.arm-riscv), with the
# suite's checkouts mounted; math must have its generated headers (`make -C
# libs/math libver-gen`), which are the same for every target:
#
#   podman run --rm --init -v "$PWD:$PWD:ro" -w "$PWD" \
#     localhost/ghoti-xarch-arm-riscv:sid-gcc16 suite/tools/xarch/mode.sh
#
# MATH=dir is math's checkout, ../../../libs/math beside this suite by default.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
MATH=${MATH:-$HERE/../../../libs/math}
GEN=$(dirname "$(dirname "$(dirname "$(find "$MATH/build" -name libver_gen.h -print -quit 2>/dev/null)")")")
[ -f "$GEN/ghoti.io/math/libver_gen.h" ] || { echo "mode.sh: no libver_gen.h: run make libver-gen in $MATH" >&2; exit 2; }
S=$(mktemp -d)
trap 'rm -r "$S"' EXIT
# The riscv64 C library here is the lp64d one; its headers name one file per ABI, which only lists missing functions.
mkdir -p "$S/abi/gnu" && touch "$S/abi/gnu/stubs-lp64.h" "$S/abi/gnu/stubs-ilp32d.h"

# name | compiler and options | emulator, or "compile" where no C library for it is here
TARGETS='x86_64|gcc|
i686 sse|i686-linux-gnu-gcc -msse2 -mfpmath=sse|qemu-i386 -L /usr/i686-linux-gnu
i686 x87|i686-linux-gnu-gcc -march=i686 -mno-sse -mfpmath=387|qemu-i386 -L /usr/i686-linux-gnu
aarch64|aarch64-linux-gnu-gcc|qemu-aarch64 -L /usr/aarch64-linux-gnu
s390x|s390x-linux-gnu-gcc|qemu-s390x -L /usr/s390x-linux-gnu
powerpc|powerpc-linux-gnu-gcc|qemu-ppc -L /usr/powerpc-linux-gnu
powerpc64|powerpc64-linux-gnu-gcc|qemu-ppc64 -L /usr/powerpc64-linux-gnu
sparc64|sparc64-linux-gnu-gcc|qemu-sparc64 -L /usr/sparc64-linux-gnu
arm hard|arm-linux-gnueabihf-gcc|qemu-arm -L /usr/arm-linux-gnueabihf
arm hard, A32|arm-linux-gnueabihf-gcc -marm|qemu-arm -L /usr/arm-linux-gnueabihf
arm softfp|arm-linux-gnueabi-gcc -march=armv7-a+fp -mfloat-abi=softfp|qemu-arm -L /usr/arm-linux-gnueabi
arm soft|arm-linux-gnueabi-gcc -mfloat-abi=soft|qemu-arm -L /usr/arm-linux-gnueabi
riscv64|riscv64-linux-gnu-gcc|qemu-riscv64 -L /usr/riscv64-linux-gnu
riscv64 soft|riscv64-linux-gnu-gcc -march=rv64imac -mabi=lp64|compile
riscv64 zfinx|riscv64-linux-gnu-gcc -march=rv64ima_zicsr_zfinx_zdinx -mabi=lp64|compile
riscv32|riscv64-linux-gnu-gcc -march=rv32imafdc_zicsr -mabi=ilp32d|compile'

n=0
pids=()
while IFS='|' read -r name cc run; do
  only=; [ "$run" = compile ] && { only=1; run=; }
  cross=${cc%% *}
  ( cd "$MATH" && CC="$cc" NM="${cross/%gcc/nm}" MODE_RUNNER="$run" MODE_COMPILE_ONLY="$only" MODE_CFLAGS="-I$GEN${only:+ -I$S/abi}" MODE_WORK="$S/$n" \
      timeout 100 tools/check-rounding-mode.sh reader ) > "$S/$n.log" 2>&1 &
  pids+=($!); names[n]=$name; n=$((n + 1))
done <<< "$TARGETS"
bad=0
for i in "${!pids[@]}"; do
  if wait "${pids[i]}"; then printf '  ok    %-15s %s\n' "${names[i]}" "$(tail -n 1 "$S/$i.log")"
  else printf '  FAIL  %-15s %s\n' "${names[i]}" "$(tail -n 5 "$S/$i.log")"; bad=1; fi
done

# A mode only the C library can see, or none that anyone has read here.
for cc in 'powerpc-linux-gnu-gcc -msoft-float' 'sparc64-linux-gnu-gcc -msoft-float'; do
  # shellcheck disable=SC2086
  if out=$(cd "$MATH" && $cc -std=c17 -Iinclude -I"$GEN" -E -include src/elementary/nearby_mode.h -x c /dev/null 2>&1 >/dev/null); then
    echo "  FAIL  $cc compiles"; bad=1
  elif [[ $out == *'cannot read the rounding mode'* ]]; then echo "  ok    refused: $cc"
  else echo "  FAIL  $cc is refused for another reason: $out"; bad=1; fi
done
# The functions that round in the current mode, over their corpus, where the seven supported targets do not already.
if [ -f "$MATH/tests/corpus/nearbyint.corpus" ]; then
  while IFS='|' read -r cc run; do
    if out=$(cd "$MATH" && MODE_CC="$cc" MODE_RUNNER="$run" MODE_FLAGS="-std=c17 -O2 -DGMATH_STATIC -Iinclude -I$GEN" MODE_REQUIRE_NATIVE=1 \
        MODE_WORK="$S/values" timeout 200 python3 tools/check-nearby-mode-plants.py 2>&1); then echo "  ok    $cc: $out"
    else echo "  FAIL  $cc: $out"; bad=1; fi
  done <<< 'arm-linux-gnueabihf-gcc|qemu-arm -L /usr/arm-linux-gnueabihf
riscv64-linux-gnu-gcc|qemu-riscv64 -L /usr/riscv64-linux-gnu'
else
  echo "  FAIL  no nearbyint corpus: run make prepare-corpora in $MATH"; bad=1
fi

[ $bad = 0 ] && echo "mode.sh: $n processor configurations read the rounding mode; 2 are refused"
exit $bad

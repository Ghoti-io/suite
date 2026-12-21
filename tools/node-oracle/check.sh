#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
#
# Check the Node oracle container against its pin (tools/node-oracle/PIN, SU-7): the digest-pinned image runs, prints the
# versions the pin states (Node, V8, ICU, CLDR, Unicode, zone database), carries the whole of ICU's data rather than the
# small subset, and answers in the root locale when asked as the pin says. Nothing is fetched: the image must be present
# (`podman pull` of the pinned reference), and the container runs with no network.
#
# Usage: check.sh [--pin FILE]
#   Prints the versions and the built-ins of the 17th edition this V8 lacks, then `check-node-oracle: ok`. Any mismatch
#   exits 1 naming the field.

set -eu

here=$(cd "$(dirname "$0")" && pwd)
pin=$here/PIN
if [ "${1:-}" = --pin ]; then
  pin=$2
fi

if command -v podman >/dev/null 2>&1; then
  engine=podman
elif command -v docker >/dev/null 2>&1; then
  engine=docker
else
  printf 'check-node-oracle: podman or docker is required.\n' >&2
  exit 1
fi

field() {
  sed -n "s/^$1=//p" "$pin"
}

image=$(field image)
[ -n "$image" ] || { printf 'check-node-oracle: %s has no image.\n' "$pin" >&2; exit 1; }
und=$(field und_environment)

probe='
const v = process.versions;
const out = {
  node: "v" + v.node, v8: v.v8, icu: v.icu, cldr: v.cldr, unicode: v.unicode, tz: v.tz,
  icu_data: process.config.variables.icu_small ? "small" : "full",
};
for (const [k, x] of Object.entries(out)) console.log(k + "=" + x);
// Full data: locales outside the English-only subset format, and the zone list is the whole database.
const locales = Intl.DateTimeFormat.supportedLocalesOf(["zu", "fil", "ar-EG", "ja", "th-TH-u-ca-buddhist"]).length;
console.log("locales_outside_the_small_set=" + locales);
console.log("zones=" + Intl.supportedValuesOf("timeZone").length);
console.log("default_locale=" + Intl.DateTimeFormat().resolvedOptions().locale);
const lacks = [];
const have = {
  "Math.sumPrecise": () => typeof Math.sumPrecise, "Iterator.concat": () => typeof Iterator.concat,
  "Uint8Array.fromBase64": () => typeof Uint8Array.fromBase64, "Uint8Array.prototype.toHex": () => typeof Uint8Array.prototype.toHex,
  "Map.prototype.getOrInsert": () => typeof Map.prototype.getOrInsert,
  "Map.prototype.getOrInsertComputed": () => typeof Map.prototype.getOrInsertComputed,
  "WeakMap.prototype.getOrInsert": () => typeof WeakMap.prototype.getOrInsert,
  "WeakMap.prototype.getOrInsertComputed": () => typeof WeakMap.prototype.getOrInsertComputed,
};
for (const [k, f] of Object.entries(have)) { let t; try { t = f(); } catch (e) { t = "undefined"; } if (t === "undefined") lacks.push(k); }
console.log("lacks=" + lacks.join(","));
'

run() {
  "$engine" run --rm --network none "$@" "$image" node --regexp-interpret-all -e "$probe"
}

plain=$(run) || { printf 'check-node-oracle: the image %s did not run (is it pulled?)\n' "$image" >&2; exit 1; }
rooted=$(run -e "$und") || exit 1

get() {
  printf '%s\n' "$1" | sed -n "s/^$2=//p"
}

status=0
for key in node v8 icu cldr unicode tz icu_data; do
  want=$(field "$key")
  got=$(get "$plain" "$key")
  if [ "$want" != "$got" ]; then
    printf 'check-node-oracle: %s is %s, the pin says %s\n' "$key" "$got" "$want" >&2
    status=1
  fi
done
if [ "$(get "$plain" locales_outside_the_small_set)" != 5 ]; then
  printf 'check-node-oracle: the container formats only %s of five locales outside the small ICU set: it is not full ICU\n' \
    "$(get "$plain" locales_outside_the_small_set)" >&2
  status=1
fi
zones=$(get "$plain" zones)
if [ "$zones" -lt 400 ]; then
  printf 'check-node-oracle: the zone list has %s entries, the whole database has more than 400\n' "$zones" >&2
  status=1
fi
if [ "$(get "$rooted" default_locale)" != und ]; then
  printf 'check-node-oracle: asked with %s the default locale is %s, not und\n' "$und" "$(get "$rooted" default_locale)" >&2
  status=1
fi
[ "$status" = 0 ] || exit 1

printf 'node %s, V8 %s, ICU %s, CLDR %s, Unicode %s, zone database %s, ICU data %s\n' \
  "$(get "$plain" node)" "$(get "$plain" v8)" "$(get "$plain" icu)" "$(get "$plain" cldr)" "$(get "$plain" unicode)" \
  "$(get "$plain" tz)" "$(get "$plain" icu_data)"
printf 'the root locale is asked for with %s and no locale argument\n' "$und"
printf '17th-edition built-ins this V8 lacks: %s\n' "$(get "$plain" lacks)"
printf 'check-node-oracle: ok\n'

#!/bin/sh
#
# One gate over every third-party data pin that two libraries must agree on.
#
# Unicode: check-ucd-pins.sh, which also covers the Unicode version that
# `locale`'s CLDR release declares (libs/locale/tools/cldr/UNICODE_VERSION).
#
# CLDR: `locale` pins the release all its data comes from; `chron` fetches one
# CLDR file, the Windows zone mapping, at a tag of its own. The two must be the
# same CLDR version. A difference in the maintenance release alone is printed,
# not refused.
#
# A pin that cannot be found is a failure, not a skip.
#
# Usage: suite/tools/check-data-pins.sh
#
# Copyright 2026 by Corey Pennycuff

set -eu

tools=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$tools/../.." && pwd)

"$tools/check-ucd-pins.sh"

read_pin() {
  if [ ! -s "$root/$1" ]; then
    printf 'check-data-pins: no pin at %s\n' "$1" >&2
    exit 1
  fi
  tr -d ' \t\n\r' < "$root/$1"
}

locale_release=$(read_pin libs/locale/tools/cldr/CLDR_RELEASE)
chron_tag=$(read_pin libs/chron/tools/tzdata/CLDR_TAG)
chron_release=$(printf '%s' "${chron_tag#release-}" | tr - .)

if [ "${locale_release%%.*}" != "${chron_release%%.*}" ]; then
  printf 'check-data-pins: locale pins CLDR %s and chron pins %s\n' \
      "$locale_release" "$chron_tag" >&2
  exit 1
fi
if [ "$locale_release" != "$chron_release" ]; then
  printf 'check-data-pins: note: locale pins CLDR %s, chron %s\n' \
      "$locale_release" "$chron_tag"
fi
printf 'CLDR pins agree on version %s.\n' "${locale_release%%.*}"

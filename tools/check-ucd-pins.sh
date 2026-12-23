#!/bin/sh
#
# Fail if two generated-table pins name different versions of the Unicode
# Character Database.
#
# `unicode` holds the tables generated from the UCD. Another library that reads
# the UCD, to generate a table or to make the questions of an oracle, has a pin of
# its own, as `text` does for its normalization oracle. A disagreement produces
# two answers for one question, in one process, with no error anywhere.
#
# Usage: suite/tools/check-ucd-pins.sh
#
# Copyright 2026 by Corey Pennycuff

set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)

found=0
mismatch=0
first_version=""
first_file=""

# Every pin, wherever a library keeps it. Found rather than listed: a library
# that grows one should be checked without this script being edited.
#
# `*_VERSION` rather than `UCD_VERSION`: a file published with each Unicode version
# can have a pin under another name, as the IDNA mapping table once did. While
# this script matched the exact name, it passed over a tree where that pin was a
# version behind.
pins=$(find "$root/libs" -name '*_VERSION' -not -path '*/third_party/*' | sort)

if [ -z "$pins" ]; then
  printf 'check-ucd-pins: no *_VERSION file anywhere under libs/.\n' >&2
  printf 'That is not a pass: it means this check could not see anything.\n' >&2
  exit 1
fi

# What was found and deliberately not treated as a pin, printed rather than
# dropped: the denominator is the part of a check like this that goes wrong, so
# a reader can see the files it skipped and say whether that is still right.
# Today these are the reference manifests - `image`'s and `regex`'s VERSIONS -
# which pin decoders, corpora and interpreters. Those carry Unicode versions of
# their own and are *allowed* to differ from these tables: an oracle behind the
# pin is a documented skew, not two answers to one question.
others=$(find "$root/libs" -name '*VERSION*' -not -name '*_VERSION' \
    -not -path '*/third_party/*' | sort)

for pin in $pins; do
  version=$(tr -d ' \t\n\r' < "$pin")
  relative=${pin#"$root"/}
  if [ -z "$version" ]; then
    printf 'check-ucd-pins: %s is empty\n' "$relative" >&2
    mismatch=1
    continue
  fi
  found=$((found + 1))
  if [ -z "$first_version" ]; then
    first_version=$version
    first_file=$relative
  elif [ "$version" != "$first_version" ]; then
    printf 'check-ucd-pins: %s pins %s and %s pins %s\n' \
        "$first_file" "$first_version" "$relative" "$version" >&2
    mismatch=1
  fi
  printf '  %-44s %s\n' "$relative" "$version"
done

if [ "$mismatch" -ne 0 ]; then
  printf '\n\033[0;31m### Two pins name different Unicode versions ###\033[0m\n' >&2
  printf '\nOne process reading both gets two answers for one question - a\n' >&2
  printf 'normalisation from one version and a property from another - with no\n' >&2
  printf 'error anywhere, and two pins in one library do that without two\n' >&2
  printf 'libraries being involved. Regenerate the tables of whichever is\n' >&2
  printf 'behind, or finish the migration that removes its pin.\n' >&2
  exit 1
fi

if [ -n "$others" ]; then
  printf '\nNot treated as table pins (reference manifests, allowed to differ):\n'
  for other in $others; do
    printf '  %s\n' "${other#"$root"/}"
  done
fi

printf '\n\033[0;32m%d Unicode pins, all %s.\033[0m\n' "$found" "$first_version"
if [ "$found" -eq 1 ]; then
  printf 'One pin left: the consolidation is finished.\n'
fi

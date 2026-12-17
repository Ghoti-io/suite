#!/bin/sh
# SPDX-License-Identifier: LGPL-3.0-only
#
# Prints a library and everything it needs, one name a line, in the order of libraries.txt (which is a
# build order), so that a cross gate builds the stack the manifest names and cannot fall behind it.
# Optional dependencies ("?name") are left out.
#
#   stack-of.sh <libraries.txt> <library>
set -eu
[ $# -eq 2 ] || { echo "usage: stack-of.sh <libraries.txt> <library>" >&2; exit 2; }
awk -v want="$2" '
  /^[ \t]*(#|$)/ { next }
  { order[++n] = $1; deps[$1] = $4 }
  END {
    if (!(want in deps)) { printf "stack-of.sh: %s is not in the manifest\n", want > "/dev/stderr"; exit 1 }
    need[want] = 1
    do {
      grew = 0
      for (lib in need) {
        m = split(deps[lib], d, ",")
        for (i = 1; i <= m; i++)
          if (d[i] != "-" && d[i] !~ /^\?/ && !(d[i] in need)) {
            if (!(d[i] in deps)) { printf "stack-of.sh: %s is not in the manifest\n", d[i] > "/dev/stderr"; exit 1 }
            need[d[i]] = 1
            grew = 1
          }
      }
    } while (grew)
    for (i = 1; i <= n; i++) if (order[i] in need) print order[i]
  }
' "$1"

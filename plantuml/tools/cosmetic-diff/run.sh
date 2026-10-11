#!/usr/bin/env bash
# 07's cosmetic rows under teoz, key by key (plan 318 slice 8). Each key
# of keys1.txt is set alone on corpus1.body (every element the shard
# draws), and each of keys2.txt on corpus2.body (what corpus1 cannot
# show: visible stereotypes, a URL, an `else`, a delay with text), and
# the oracle's SVG is compared with the same corpus drawn plain:
#
#   GEOMETRY: <element> <attr> <old> -> <new>    a coordinate moved
#   (<baseline shape> :: <attr> <old> -> <new> xN)  a paint changed, N shapes
#   (no change)
#
# A key is set to #ABCDEF unless keys*.txt gives a value after a tab.
# The 2026-10-11 run, classified, is 07-skinparam-and-style.md's
# "Under teoz: the cosmetic rows, key by key".
#
#   plantuml/tools/cosmetic-diff/run.sh > report.txt
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
oracle="$here/../../oracle.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
for n in 1 2; do
  perl "$here/blocks.pl" "$here/keys$n.txt" '#ABCDEF' "$here/corpus$n.body" > "$work/in$n.puml"
  "$oracle" svg < "$work/in$n.puml" > "$work/out$n.svg"
  echo "### corpus$n.body"
  perl "$here/diff.pl" "$here/keys$n.txt" < "$work/out$n.svg"
done

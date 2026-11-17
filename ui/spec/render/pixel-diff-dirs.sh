#!/usr/bin/env bash
# The pixels by which each same-named pair of PNGs in two directories
# differ, as diff-pixels.sh counts them.
#
#   bash pixel-diff-dirs.sh <dir A> <dir B> [fuzz]
#
# One line per name found in either directory, in `LC_ALL=C` order, TAB
# separated:
#   <name>  <count>      both have it; <count> pixels differ at <fuzz>
#   <name>  ERR          both have it, and diff-pixels.sh could not compare
#                        them (its reason goes to stderr)
#   <name>  only-in-a    A has it and B does not (only-in-b, the other way)
# FUZZ defaults to 0. Exit 0 when every pair exists in both and none
# differs, 1 when any differs or is missing from one side, 2 when any
# pair could not be compared, a directory cannot be read, neither holds
# a PNG, or a PNG's name has a newline. A symlink to a PNG is read as
# that PNG.
#
# `just box-pixel-diff` runs this inside a build on the build box, and
# its output is the same file a run of this on the laptop writes for the
# same pairs, which is how that target is shown to be faithful.
set -uo pipefail
a=${1:?usage: pixel-diff-dirs.sh <dir A> <dir B> [fuzz]}
b=${2:?usage: pixel-diff-dirs.sh <dir A> <dir B> [fuzz]}
fuzz=${3:-0}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
for d in "$a" "$b"; do
  [ -d "$d" ] && [ -r "$d" ] || { echo "pixel-diff-dirs: $d is not a readable directory" >&2; exit 2; }
done
export MAGICK_THREAD_LIMIT=1

# A symlink to a PNG counts as that PNG (`-xtype f`). A name holding a
# newline cannot be one line of the output, so it is refused.
names=$({ (cd "$a" && find . -maxdepth 1 -name '*.png' \( -type f -o -xtype f \)); \
          (cd "$b" && find . -maxdepth 1 -name '*.png' \( -type f -o -xtype f \)); } \
        | sed 's|^\./||' | LC_ALL=C sort -u)
nl=$'\n'
for d in "$a" "$b"; do
  if [ -n "$(cd "$d" && find . -maxdepth 1 -name '*.png' -name "*${nl}*" -print -quit)" ]; then
    echo "pixel-diff-dirs: $d holds a PNG whose name has a newline; rename it" >&2; exit 2
  fi
done
# No pair at all is not "no pair differs".
if [ -z "$names" ]; then
  echo "pixel-diff-dirs: no PNGs in $a or $b, so there is nothing to compare" >&2; exit 2
fi

status=0
while IFS= read -r name; do
  if [ ! -f "$b/$name" ]; then
    printf '%s\tonly-in-a\n' "$name"; [ "$status" = 2 ] || status=1; continue
  fi
  if [ ! -f "$a/$name" ]; then
    printf '%s\tonly-in-b\n' "$name"; [ "$status" = 2 ] || status=1; continue
  fi
  if count=$(bash "$here/diff-pixels.sh" "$a/$name" "$b/$name" "$fuzz"); then
    printf '%s\t%s\n' "$name" "$count"
    if [ "$count" != 0 ] && [ "$status" = 0 ]; then status=1; fi
  else
    printf '%s\tERR\n' "$name"
    status=2
  fi
done <<< "$names"
exit "$status"

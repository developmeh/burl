#!/usr/bin/env bash
# control.sh LIST BASE LANE OUT: the base-against-lane control.
# For each source in LIST (one path per line), run BASE and LANE with
# `-tsvg -pipe` and write one verdict line to OUT:
#   SAME0 / SAME200      both drew (SVG bytes equal) or both refused (same message)
#   SVGDIFF              both drew, and the SVGs differ
#   RENAMED [a] -> [b]   both refused, under different names
#   MOVED x->y           one drew and the other refused
#   ERR <why>            the source is missing or empty, or either binary
#                        exited with neither 0 nor 200 (a crash)
# A source that cannot be read is never "same": every ERR is counted, and
# the script exits 1 when there is one, after printing the tally. Written
# lane-puml-creoledisplay (2026-10-16), after a cleanup deleted a running
# control's inputs and the loop it replaces counted them as agreement.
set -u
list=$1 base=$2 lane=$3 out=$4
work=$(mktemp -d)
: > "$out"
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if [ ! -s "$f" ]; then echo "ERR missing or empty: $f" >> "$out"; continue; fi
  "$base" -tsvg -pipe < "$f" > "$work/b.svg" 2> "$work/b.err"; be=$?
  "$lane" -tsvg -pipe < "$f" > "$work/l.svg" 2> "$work/l.err"; le=$?
  if [ "$be" -ne 0 ] && [ "$be" -ne 200 ] || [ "$le" -ne 0 ] && [ "$le" -ne 200 ]; then
    echo "ERR exit base=$be lane=$le: $f" >> "$out"; continue
  fi
  bm=$(sed -n 3p "$work/b.err" | sed 's/ (line [0-9]*)//')
  lm=$(sed -n 3p "$work/l.err" | sed 's/ (line [0-9]*)//')
  if [ "$be" -ne "$le" ]; then echo "MOVED $be->$le $f" >> "$out"
  elif [ "$be" -eq 0 ]; then cmp -s "$work/b.svg" "$work/l.svg" && echo "SAME0 $f" >> "$out" || echo "SVGDIFF $f" >> "$out"
  elif [ "$bm" != "$lm" ]; then echo "RENAMED $f [$bm] -> [$lm]" >> "$out"
  else echo "SAME200 $f" >> "$out"; fi
done < "$list"
rm -r "$work"
awk '{print $1, ($1=="MOVED"?$2:"")}' "$out" | sort | uniq -c
errs=$(grep -c '^ERR' "$out")
[ "$errs" -eq 0 ] || { echo "control FAILED: $errs ERR line(s); see $out" >&2; exit 1; }

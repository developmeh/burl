#!/usr/bin/env bash
# control.sh LIST BASE LANE OUT: the base-against-lane control.
# For each source in LIST (one path per line), run BASE and LANE with
# `-tsvg -pipe` and write one verdict line to OUT:
#   SAME0 / SAME200      both drew (SVG bytes equal) or both refused (same message)
#   SVGDIFF              both drew, and the SVGs differ
#   RENAMED [a] -> [b]   both refused, under different names
#   MOVED x->y           one drew and the other refused
#   ERR <why>            the source is missing or empty, either binary
#                        exited with neither 0 nor 200 (a crash), one
#                        exited 0 and wrote no SVG document, or one exited
#                        200 and named no refusal
# A source that cannot be read is never "same": every ERR is counted, and
# the script exits 1 when there is one, after printing the tally. So does a
# run whose verdicts are fewer than the list's sources. Written
# lane-puml-creoledisplay (2026-10-16), after a cleanup deleted a running
# control's inputs and the loop it replaces counted them as agreement.
set -u
# `control.sh --tally LIST OUT`: only the tally and the two checks below,
# over an OUT already written -- the box run (`just box-control`) judges
# LIST in chunks at once and concatenates their OUTs in LIST order, then
# tallies the whole here, so its count and its exit status are this
# script's own (plan 281, BOXCONTROL).
tally() {
  awk '{print $1, ($1=="MOVED"?$2:"")}' "$out" | sort | uniq -c
  errs=$(grep -c '^ERR' "$out")
  [ "$errs" -eq 0 ] || { echo "control FAILED: $errs ERR line(s); see $out" >&2; exit 1; }
  # One verdict per source the list names (its non-empty lines, a last line
  # with no newline included): fewer is a source the loop never judged.
  want=$(grep -c . "$list"); got=$(wc -l < "$out")
  [ "$got" -eq "$want" ] || { echo "control FAILED: $got verdict(s) for $want source(s) in $list" >&2; exit 1; }
}
if [ "${1:-}" = --tally ]; then list=$2 out=$3; tally; exit 0; fi
list=$1 base=$2 lane=$3 out=$4
work=$(mktemp -d)
: > "$out"
# An SVG document: an `<svg` root, the file ending `</svg>`. Not a parse;
# enough to tell a page from an error text or stray output, which read SAME0
# against themselves (burl-ff's judgehard pass, 2026-10-16).
svg_doc() { grep -q '<svg[ >]' "$1" && [ "$(tr -d '[:space:]' < "$1" | tail -c 6)" = "</svg>" ]; }
# `|| [ -n "$f" ]`: a list with no final newline kept its last source out of
# the loop, and the run passed on the rest (burl-ff, the same pass).
while IFS= read -r f || [ -n "$f" ]; do
  [ -z "$f" ] && continue
  if [ ! -s "$f" ]; then echo "ERR missing or empty: $f" >> "$out"; continue; fi
  "$base" -tsvg -pipe < "$f" > "$work/b.svg" 2> "$work/b.err"; be=$?
  "$lane" -tsvg -pipe < "$f" > "$work/l.svg" 2> "$work/l.err"; le=$?
  # Each side's test grouped on its own: `A && B || C && D` is
  # `((A && B) || C) && D` in the shell, which let a BASE crash beside a
  # LANE refusal read as MOVED (burl-ff's CR-4 pass, 2026-10-16).
  if { [ "$be" -ne 0 ] && [ "$be" -ne 200 ]; } || { [ "$le" -ne 0 ] && [ "$le" -ne 200 ]; }; then
    echo "ERR exit base=$be lane=$le: $f" >> "$out"; continue
  fi
  # A binary that exits 0 has drawn a page; one that wrote nothing is not
  # "the same" as another that wrote nothing (burl-ff's CR-4 pass).
  if { [ "$be" -eq 0 ] && [ ! -s "$work/b.svg" ]; } || { [ "$le" -eq 0 ] && [ ! -s "$work/l.svg" ]; }; then
    echo "ERR empty SVG on exit 0 base=$be lane=$le: $f" >> "$out"; continue
  fi
  if { [ "$be" -eq 0 ] && ! svg_doc "$work/b.svg"; } || { [ "$le" -eq 0 ] && ! svg_doc "$work/l.svg"; }; then
    echo "ERR no SVG document on exit 0 base=$be lane=$le: $f" >> "$out"; continue
  fi
  bm=$(sed -n 3p "$work/b.err" | sed 's/ (line [0-9]*)//')
  lm=$(sed -n 3p "$work/l.err" | sed 's/ (line [0-9]*)//')
  # A refusal names what it refuses; one that names nothing read SAME200
  # against itself and RENAMED against a named one (burl-ff, the same pass),
  # and so did one naming only a blank (burl-ff's re-check, judgehard2).
  if { [ "$be" -eq 200 ] && [ -z "${bm//[[:space:]]/}" ]; } || { [ "$le" -eq 200 ] && [ -z "${lm//[[:space:]]/}" ]; }; then
    echo "ERR a refusal naming nothing base=$be lane=$le: $f" >> "$out"; continue
  fi
  if [ "$be" -ne "$le" ]; then echo "MOVED $be->$le $f" >> "$out"
  elif [ "$be" -eq 0 ]; then cmp -s "$work/b.svg" "$work/l.svg" && echo "SAME0 $f" >> "$out" || echo "SVGDIFF $f" >> "$out"
  elif [ "$bm" != "$lm" ]; then echo "RENAMED $f [$bm] -> [$lm]" >> "$out"
  else echo "SAME200 $f" >> "$out"; fi
done < "$list"
rm -r "$work"
tally

#!/usr/bin/env bash
# Plan 318 slice C: the pages judged against 1.2026.8's own PNG, never an
# SVG rasteriser. A combining mark Java2D leaves unshaped (no codepoint in
# its run passes Java's gate, formal-spec 10 S3) is drawn at the pen by
# 1.2026.8 and by the shard (coordinator, 2026-10-15, Q1 (a)); resvg and
# rsvg shape it, so the raster checks' references would call the right
# picture wrong. Each source in ORACLE_PNG_DIR is drawn by the shard and by
# the picture oracle, at 1x, the only size the oracle draws.
#
# The instrument (formal-spec 10 T15): pixels differing at a 25% fuzz, no
# blur, as a fraction of the page. The 1 px blur of the raster checks
# hides a whole-pixel shift at 1x. Java snaps glyphs to whole pixels and
# writes a 64-colour palette, so even a page with no marks differs by
# about 0.2%. Each page is therefore judged against its TWIN, the same
# source with every Mn removed: the page may differ from the oracle by at
# most LIMIT more than its twin does.
#
# Two controls per page, each of which must FAIL the limit, or the page
# fails as blind:
# - the shard's PNG moved one pixel right;
# - the shard with Java's gate forced open (`Shape.shaped?` always true,
#   built here from a copy of src/): the marks shaped, as resvg places
#   them. Measured 2026-10-15 on marks-gate-off: twin 0.2156%, shard
#   0.2188%, forced 0.3339%, shifted 2.7183%.
#
#     oracle-png-check.sh ORACLE_PNG_DIR PICTURE_ORACLE WORK_DIR
set -euo pipefail
dir=$1 oracle=$2 work=$3
limit=0.0005
export MAGICK_THREAD_LIMIT=1
mkdir -p "$work/forced"
crystal build src/plantuml_cli.cr -o "$work/shard"
# The forced copy needs every directory the build reads at compile time:
# `src/` and the bundled `stdlib/` that `preproc.cr` reads (09 S12).
cp -r src stdlib "$work/forced/"
shape="$work/forced/src/plantuml/pdf/shape.cr"
perl -0pi -e 's/(def self\.shaped\?\(text : String\) : Bool\n)/$1      return true\n/' "$shape"
if cmp -s "$shape" src/plantuml/pdf/shape.cr; then echo "oracle-png: the forced-gate control did not apply"; exit 1; fi
(cd "$work/forced" && crystal build src/plantuml_cli.cr -o "$work/forced-shard")
frac() {
  local ae wh
  ae=$(magick compare -metric AE -fuzz 25% "$1" "$2" null: 2>&1 | cut -d' ' -f1)
  wh=$(magick identify -format '%w %h' "$1")
  awk -v ae="$ae" -v wh="$wh" 'BEGIN { split(wh, d, " "); printf "%.6f", ae / (d[1] * d[2]) }'
}
fail=0
for src in "$dir"/*.puml; do
  name=$(basename "$src" .puml)
  w="$work/$name"
  mkdir -p "$w"
  perl -CSD -pe 's/\p{Mn}//g' "$src" > "$w/twin.puml"
  "$oracle" -tpng -pipe < "$src" > "$w/oracle.png"
  "$oracle" -tpng -pipe < "$w/twin.puml" > "$w/twin-oracle.png"
  "$work/shard" -tpng -pipe < "$src" > "$w/shard.png"
  "$work/shard" -tpng -pipe < "$w/twin.puml" > "$w/twin-shard.png"
  "$work/forced-shard" -tpng -pipe < "$src" > "$w/forced.png"
  magick "$w/shard.png" -background white -splice 1x0 -gravity east -chop 1x0 +gravity "$w/shifted.png"
  twin=$(frac "$w/twin-oracle.png" "$w/twin-shard.png")
  page=$(frac "$w/oracle.png" "$w/shard.png")
  forced=$(frac "$w/oracle.png" "$w/forced.png")
  shifted=$(frac "$w/oracle.png" "$w/shifted.png")
  verdict=$(awk -v t="$twin" -v p="$page" -v f="$forced" -v s="$shifted" -v l="$limit" 'BEGIN {
    if (p - t > l) print "FAIL"; else if (f - t <= l) print "BLIND (the forced-gate control passes)";
    else if (s - t <= l) print "BLIND (the 1 px shift passes)"; else print "ok" }')
  echo "$verdict $name: $page against the oracle's PNG, twin $twin (limit +$limit); controls: forced gate $forced, 1 px shift $shifted"
  [ "$verdict" = ok ] || fail=1
done
echo "oracle-png: $([ $fail = 0 ] && echo 'every page within its twin' || echo FAILED)"
exit $fail

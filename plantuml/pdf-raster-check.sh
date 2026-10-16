#!/usr/bin/env bash
# Plan 318 slice 9b: the PDF the CLI ships, judged against an SVG
# rasteriser. Each source under RASTER_DIR is laid out and listed as the
# CLI does (`tools/raster_inputs.cr`); that one list is written as a PDF
# and as the SVG the reference rasterises. The render fixtures named in
# RASTER_DIR/oracle-svgs.txt are the oracle's own SVG, painted from the
# list read back from them (`svg_list.cr`). Their italic is the oracle's;
# the shard's own is in the stereotype sources (stereotype-font-size).
#
# Both are rasterised at 8x (the PDF by pdftoppm at 576 dpi), blurred
# 1 px and compared with a 25% fuzz. A page with bold is compared with
# rsvg-convert, which draws the variable font's bold; any other, italic
# included, with resvg and the pinned Noto Sans Italic, because rsvg
# kerns whatever `font-kerning` says (italic «Y» 0.393% against rsvg,
# 0.013% against unkerned resvg, measured 2026-10-11; see
# png-raster-check.sh). The limits are 0.1% of
# pixels, and 0.35% for a page with bold (Paul, 2026-10-05: "0.1% /
# 0.35%"; two correct SVG renderers disagree by up to 0.307% on bold,
# and text 1 px off moves 0.53%). The reference draws without kerning
# (`style="font-kerning:none"` on each `<text>`; the attribute form is
# ignored by resvg), as the shard and Java measure. Each page's control:
# the PDF's raster moved one canvas pixel must FAIL its limit, or the
# page fails as blind. The PDF refuses nothing the shard draws, so a
# refusal fails. A page whose longest bold run is over 12 characters
# is not compared with rsvg, which stretches its real bold face to
# `textLength` against the shard's synthetic bold (Paul, 2026-10-11:
# "Self-check plus rsvg"): png-raster judges it, the shard's PNG against
# this PDF, and it is reported here as SELF. Pages run in parallel, at
# most 4 at once (lane-puml-heavy, 2026-10-11), one ImageMagick thread
# each, the blurred images as MIFF.
#
#     pdf-raster-check.sh RASTER_DIR RENDER_DIR NOTO_DIR HACK_DIR WORK_DIR
#
# HACK_DIR holds Hack-Regular.ttf, the face the oracle's fonts.conf gives
# `monospace`: the warnings banner's text (07 T138).
set -euo pipefail
raster=$1 render=$2 noto=$3 hack=$4 work=$5
jobs=${NIX_BUILD_CORES:-0}
[ "$jobs" -gt 0 ] || jobs=$(nproc)
jobs=$((jobs > 4 ? 4 : jobs))
mkdir -p "$work/fc"
cat > "$work/fc/fonts.conf" <<CONF
<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>$noto</dir><dir>$hack</dir><cachedir>$work/fc/cache</cachedir><alias binding="same"><family>sans-serif</family><prefer><family>Noto Sans</family></prefer></alias><alias binding="same"><family>monospace</family><prefer><family>Hack</family></prefer></alias></fontconfig>
CONF
cp "$raster"/*.puml "$work"/
grep -v '^#' "$raster/oracle-svgs.txt" | while read -r f; do cp "$render/$f" "$work/oracle-svg--$f"; done
crystal build tools/raster_inputs.cr -o "$work/raster_inputs"
# The pages: every source and every oracle SVG, never an intermediate
# (`.ref.svg`) that a reused work directory still holds.
for f in "$work"/*.puml "$work"/oracle-svg--*.svg; do
  case "$f" in *.ref.svg) continue ;; esac
  printf '%s\0' "${f%.*}"
done > "$work/pages.list"
while IFS= read -r -d '' base; do
  if [ -e "$base.puml" ]; then printf '%s\0' "$base.puml"; else printf '%s\0' "$base.svg"; fi
done < "$work/pages.list" | xargs -0 -P "$jobs" -n 4 "$work/raster_inputs" pdf 1

# The longest bold text run in an SVG, in characters (a `&#N;` counts one).
longest_bold() {
  perl -ne 'while (/<text\b[^>]*font-weight="700"[^>]*>([^<]*)<\/text>/g) { my $t = $1; $t =~ s/&#?\w+;/x/g; $m = length($t) if length($t) > $m } END { print $m + 0 }' "$1"
}

fraction() {
  local differ total
  differ=$(magick compare -metric AE -fuzz 25% "$1" "$2" null: 2>&1 | cut -d' ' -f1 || true)
  if ! [[ "$differ" =~ ^[0-9.]+(e[+-]?[0-9]+)?$ ]]; then echo "none"; return; fi
  total=$(magick identify -format '%[fx:w*h]' "$1")
  awk -v d="$differ" -v t="$total" 'BEGIN { printf "%.5f", d / t }'
}

# One page's verdict, written to `<name>.result` as one line.
page() {
  local base=$1 name svg limit geometry ref ratio control verdict bold
  name=$(basename "$base") svg=$base.svg
  # Nothing a previous run left in a reused work directory is read.
  rm -f "$base.result" "$base.ref.svg" "$base.s8.png" "$base.p8.png" "$base".*.miff
  if [ -e "$base.refused" ]; then
    echo "FAIL $name: refused: $(cat "$base.refused")" > "$base.result"; return
  fi
  bold=$(longest_bold "$svg")
  if [ "$bold" -gt 12 ]; then
    echo "SELF $name: a bold run of $bold, judged by png-raster's self-check against this PDF" > "$base.result"; return
  fi
  limit=0.001
  grep -q 'font-weight="700"' "$svg" && limit=0.0035
  # `\sstyle=`, not `\bstyle=`, which also matches inside `font-style=`.
  perl -pe 's/<text\b(?![^>]*\sstyle=)/<text style="font-kerning:none"/g; s/<text\b([^>]*\s)style="(?!font-kerning)/<text$1style="font-kerning:none;/g' "$svg" > "$base.ref.svg"
  if grep -q 'font-weight="700"' "$svg"; then
    ref=rsvg
    FONTCONFIG_FILE="$work/fc/fonts.conf" rsvg-convert -z 8 "$base.ref.svg" -o "$base.s8.png"
  else
    ref=resvg
    resvg --skip-system-fonts --use-font-file "$noto/NotoSans.ttf" --use-font-file "$noto/NotoSans-Italic.ttf" --use-font-file "$hack/Hack-Regular.ttf" --sans-serif-family "Noto Sans" --monospace-family "Hack" --zoom 8 "$base.ref.svg" "$base.s8.png"
  fi
  pdftoppm -r 576 -png -singlefile "$base.pdf" "$base.p8"
  geometry=$(magick identify -format '%wx%h' "$base.s8.png")
  if [ "$(magick identify -format '%wx%h' "$base.p8.png")" != "$geometry" ]; then
    echo "FAIL $name: the PDF's page is not the SVG's size" > "$base.result"; return
  fi
  magick "$base.s8.png" -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.s8b.miff"
  magick "$base.p8.png" -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.p8b.miff"
  magick "$base.p8.png" -background white -splice 8x0 -crop "$geometry+0+0" +repage -flatten -alpha off -colorspace gray -blur 0x1 "$base.shiftb.miff"
  ratio=$(fraction "$base.s8b.miff" "$base.p8b.miff")
  control=$(fraction "$base.s8b.miff" "$base.shiftb.miff")
  if [ "$ratio" = none ] || [ "$control" = none ]; then
    echo "FAIL $name: compare gave no count" > "$base.result"; return
  fi
  verdict=$(awk -v r="$ratio" -v c="$control" -v l="$limit" 'BEGIN { print (c <= l) ? "BLIND" : (r <= l) ? "ok" : "FAIL" }')
  echo "$verdict $name: $ratio of pixels against $ref (limit $limit; 1 px shift $control)" > "$base.result"
}
export -f page fraction longest_bold
export work noto hack
# One OpenMP thread per magick. By default each takes 13 on this 14-core
# host. Measured 2026-10-11 on the 83 pages, this check's own runnable
# threads: default mean 2.4, peak 13, build 488 s; one thread mean 0.9,
# peak 2, build 419 s, the same verdicts. (Paul, 2026-10-11: "java and
# magick the latter seems heavier".)
export MAGICK_THREAD_LIMIT=1
# A page whose job dies leaves no verdict, and fails below.
xargs -0 -P "$jobs" -n 1 bash -c 'page "$1"' _ < "$work/pages.list" || true

expected=0 compared=0 failed=0 self=0
while IFS= read -r -d '' base; do
  name=$(basename "$base")
  expected=$((expected + 1))
  if [ ! -s "$base.result" ]; then
    echo "FAIL $name: no verdict"; failed=$((failed + 1)); continue
  fi
  line=$(cat "$base.result")
  echo "$line"
  case "$line" in
    ok\ *) compared=$((compared + 1)) ;;
    SELF\ *) self=$((self + 1)) ;;
    FAIL\ *": refused: "* | FAIL\ *"the SVG's size" | FAIL\ *"no count") failed=$((failed + 1)) ;;
    *) compared=$((compared + 1)); failed=$((failed + 1)) ;;
  esac
done < "$work/pages.list"
echo "pdf-raster: $compared compared of $expected, $self judged by png-raster's self-check, $failed failed"
[ "$compared" -gt 0 ] && [ $((compared + self)) -eq "$expected" ] && [ "$failed" -eq 0 ]

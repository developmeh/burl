#!/usr/bin/env bash
# Plan 318 slice 10: the PNG the CLI ships, judged against the shard's own
# PDF and against an SVG rasteriser. Each source under RASTER_DIR is laid
# out and listed as the CLI does (`Page.build(Layout.compute(...))`,
# `tools/raster_inputs.cr`); that one list is painted at 8x by the shard's
# rasteriser, written as the PDF the self-check reads, and written as the
# SVG the reference rasterises. The render fixtures named in
# RASTER_DIR/oracle-svgs.txt are the oracle's own SVG, not the shard's:
# they are painted from the list read back from them (`svg_list.cr`). Their
# italic is the oracle's; the shard's own is in stereotype-font-size.
#
# Every image is cropped to the PNG's canvas (the SVG's minus one each
# way, as the oracle draws it), blurred 1 px and compared with a 25%
# fuzz: slice 9's instrument. Two comparisons per page, each with its own
# limit, and a page passes only if both do:
#
# - The self-check: the PNG against the same list's PDF, rasterised by
#   poppler at 8x, within 0.1%. Every page, bold of any length included
#   (Paul, 2026-10-11: "Self-check plus rsvg"). It judges the PNG's
#   drawing against the PDF's, so it says nothing about whether both are
#   PlantUML's; the reference below does that.
# - The reference: a page with bold against rsvg-convert, which draws
#   the variable font's bold (Paul, 2026-10-06: bold "rsvg only"); any
#   other, italic included, against resvg with the pinned Noto Sans and
#   Noto Sans Italic, because rsvg's placement drifts on long regular
#   strings (rsvg against resvg up to 0.136%, spacing-delay-trim) and rsvg
#   kerns whatever the style says (below). Italic measured 2026-10-11
#   against the shard's unkerned PDF: resvg 0.013% on «Y», «V», «A» and
#   «H»; with the italic face withheld, 0.30-0.38%, so resvg draws the
#   face; rsvg 0.393% on «Y» and 0.245% on «V». The limits are Paul's
#   PDF ones: 0.1%, and 0.35% with bold (2026-10-05: "0.1% / 0.35%").
#   rsvg stretches its real bold face to `textLength` and the shard
#   draws synthetic bold, so the gap grows with the string (burl-ff: 216
#   of 540 long-bold pages over 0.35%, up to 2.86%). So a page whose
#   longest bold run is over LONG_BOLD characters is judged by the
#   self-check alone: 12 is the longest bold run in the corpus when this
#   was written (spacing-divider-gaps, `divider text`, the worst bold
#   page at 0.252%), and `a medium title here` (19) was 0.643%.
#
# The reference draws without kerning, as the shard and Java measure
# (burl-ff, 2026-10-11): each `<text>` gets `style="font-kerning:none"`.
# The style form, not the `font-kerning="none"` attribute, which resvg
# ignores (its pixels move by exactly 0). rsvg ignores both forms (burl-fb,
# and 0 pixels moved on five italic pages here), which is why it judges
# bold only, where Paul's ruling puts it.
#
# Each comparison's control: the PNG moved one canvas pixel (8 here)
# right must FAIL that comparison's limit, or the page fails as one the
# instrument is blind on. A refusal fails. Pages run in parallel, at most
# 4 at once (lane-puml-heavy, 2026-10-11: a full check runs this beside
# the oracle's JVMs), one ImageMagick thread each, with the blurred
# images as MIFF (lossless, and without PNG's compression, which was
# most of the time).
#
#     png-raster-check.sh RASTER_DIR RENDER_DIR NOTO_DIR HACK_DIR WORK_DIR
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
done < "$work/pages.list" | xargs -0 -P "$jobs" -n 4 "$work/raster_inputs" png 8

# The fraction of pixels differing between two blurred images, or a
# word when compare gives no count.
fraction() {
  local differ total
  differ=$(magick compare -metric AE -fuzz 25% "$1" "$2" null: 2>&1 | cut -d' ' -f1 || true)
  if ! [[ "$differ" =~ ^[0-9.]+(e[+-]?[0-9]+)?$ ]]; then echo "none"; return; fi
  total=$(magick identify -format '%[fx:w*h]' "$1")
  awk -v d="$differ" -v t="$total" 'BEGIN { printf "%.5f", d / t }'
}

# The longest bold text run in an SVG, in characters (a `&#N;` counts one).
longest_bold() {
  perl -ne 'while (/<text\b[^>]*font-weight="700"[^>]*>([^<]*)<\/text>/g) { my $t = $1; $t =~ s/&#?\w+;/x/g; $m = length($t) if length($t) > $m } END { print $m + 0 }' "$1"
}

# A verdict from a ratio, its control and its limit.
judge() {
  awk -v r="$1" -v c="$2" -v l="$3" 'BEGIN { print (c <= l) ? "BLIND" : (r <= l) ? "ok" : "FAIL" }'
}

# One page's verdict, written to `<name>.result` as one line.
page() {
  local base=$1 name svg limit geometry ref bold self self_control self_verdict ratio="" control="" verdict ref_text v
  name=$(basename "$base") svg=$base.svg
  # Nothing a previous run left in a reused work directory is read.
  rm -f "$base.result" "$base.ref.svg" "$base.s8full.png" "$base.d8.png" "$base".*.miff
  if [ -e "$base.refused" ]; then
    echo "FAIL $name: refused: $(cat "$base.refused")" > "$base.result"; return
  fi
  # The canvas the PNG must have, from the SVG alone.
  geometry=$(sed -n 's/.*viewBox="0 0 \([0-9.]*\) \([0-9.]*\)".*/\1 \2/p' "$svg" | head -1 | awk '{ printf "%dx%d", ($1 - 1) * 8, ($2 - 1) * 8 }')
  if [ "$(magick identify -format '%wx%h' "$base.png")" != "$geometry" ]; then
    echo "FAIL $name: the PNG is not the SVG's canvas minus one" > "$base.result"; return
  fi
  magick "$base.png" -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.p8b.miff"
  magick "$base.png" -background white -splice 8x0 -crop "$geometry+0+0" +repage -flatten -alpha off -colorspace gray -blur 0x1 "$base.shiftb.miff"

  # The self-check: the same list's PDF, at the same zoom.
  pdftoppm -r 576 -png -singlefile "$base.pdf" "$base.d8"
  magick "$base.d8.png" -crop "$geometry+0+0" +repage -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.d8b.miff"
  self=$(fraction "$base.d8b.miff" "$base.p8b.miff")
  self_control=$(fraction "$base.d8b.miff" "$base.shiftb.miff")

  # The reference rasteriser, unless the bold is too long for rsvg.
  bold=$(longest_bold "$svg")
  limit=0.001
  [ "$bold" -gt 0 ] && limit=0.0035
  if [ "$bold" -gt "${LONG_BOLD:-12}" ]; then
    ref="none (a bold run of $bold)"
  else
    # `\sstyle=`, not `\bstyle=`, which also matches inside `font-style=`.
    perl -pe 's/<text\b(?![^>]*\sstyle=)/<text style="font-kerning:none"/g; s/<text\b([^>]*\s)style="(?!font-kerning)/<text$1style="font-kerning:none;/g' "$svg" > "$base.ref.svg"
    if [ "$bold" -gt 0 ]; then
      ref=rsvg
      FONTCONFIG_FILE="$work/fc/fonts.conf" rsvg-convert -z 8 "$base.ref.svg" -o "$base.s8full.png"
    else
      ref=resvg
      resvg --skip-system-fonts --use-font-file "$noto/NotoSans.ttf" --use-font-file "$noto/NotoSans-Italic.ttf" --use-font-file "$hack/Hack-Regular.ttf" --sans-serif-family "Noto Sans" --monospace-family "Hack" --zoom 8 "$base.ref.svg" "$base.s8full.png"
    fi
    magick "$base.s8full.png" -crop "$geometry+0+0" +repage -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.s8b.miff"
    ratio=$(fraction "$base.s8b.miff" "$base.p8b.miff")
    control=$(fraction "$base.s8b.miff" "$base.shiftb.miff")
  fi
  for v in "$self" "$self_control" $ratio $control; do
    if [ "$v" = none ]; then echo "FAIL $name: compare gave no count" > "$base.result"; return; fi
  done
  self_verdict=$(judge "$self" "$self_control" 0.001)
  if [ -n "$ratio" ]; then
    verdict=$(judge "$ratio" "$control" "$limit")
    ref_text="$ratio against $ref (limit $limit; 1 px shift $control)"
  else
    verdict=ok ref_text="no reference: $ref"
  fi
  # BLIND outranks FAIL outranks ok, across the two comparisons.
  for v in BLIND FAIL ok; do
    if [ "$self_verdict" = "$v" ] || [ "$verdict" = "$v" ]; then break; fi
  done
  echo "$v $name: $self against its PDF (limit 0.001; 1 px shift $self_control); $ref_text" > "$base.result"
}
export -f page fraction longest_bold judge
export work noto hack
export MAGICK_THREAD_LIMIT=1
# A page whose job dies leaves no verdict, and fails below.
xargs -0 -P "$jobs" -n 1 bash -c 'page "$1"' _ < "$work/pages.list" || true

# The verdicts in input order; a page with no verdict fails.
expected=0 compared=0 failed=0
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
    FAIL\ *": refused: "* | FAIL\ *"canvas minus one" | FAIL\ *"no count") failed=$((failed + 1)) ;;
    *) compared=$((compared + 1)); failed=$((failed + 1)) ;;
  esac
done < "$work/pages.list"
echo "png-raster: $compared compared of $expected, $failed failed"
[ "$compared" -gt 0 ] && [ "$compared" -eq "$expected" ] && [ "$failed" -eq 0 ]

#!/usr/bin/env bash
# Plan 318 slice 9b: every render fixture's SVG drawn as a PDF (from the
# display list the SVG reads back to, `tools/svg_list.cr`), both
# rasterised at 8x, both blurred 1 px, and compared with a 25% fuzz. A
# page with bold or italic is compared with rsvg-convert, which draws
# the variable font's bold and the pinned italic face; any other with
# resvg. The limits are 0.1% of pixels, and 0.35% for a page with bold
# (Paul, 2026-10-05: "0.1% / 0.35%"; two correct SVG renderers disagree
# by up to 0.307% on bold, and text 1 px off moves 0.53%). The PDF
# refuses nothing the shard draws, so a refusal fails.
#
#     pdf-raster-check.sh FIXTURE_DIR NOTO_DIR WORK_DIR
set -euo pipefail
fixtures=$1 noto=$2 work=$3
mkdir -p "$work/fc"
cat > "$work/fc/fonts.conf" <<CONF
<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>$noto</dir><cachedir>$work/fc/cache</cachedir><alias binding="same"><family>sans-serif</family><prefer><family>Noto Sans</family></prefer></alias></fontconfig>
CONF
cp "$fixtures"/*.svg "$work"/
crystal run tools/svg_to_pdf.cr -- "$work"/*.svg
expected=0 compared=0 failed=0
for svg in "$work"/*.svg; do
  base=${svg%.svg} name=$(basename "$base")
  expected=$((expected + 1))
  if [ -e "$base.refused" ]; then
    echo "FAIL $name: refused: $(cat "$base.refused")"; failed=$((failed + 1)); continue
  fi
  limit=0.001
  grep -q 'font-weight="700"' "$svg" && limit=0.0035
  if grep -q 'font-weight="700"\|font-style="italic"' "$svg"; then
    ref=rsvg
    FONTCONFIG_FILE="$work/fc/fonts.conf" rsvg-convert -z 8 "$svg" -o "$base.s8.png"
  else
    ref=resvg
    resvg --skip-system-fonts --use-font-file "$noto/NotoSans.ttf" --sans-serif-family "Noto Sans" --zoom 8 "$svg" "$base.s8.png"
  fi
  pdftoppm -r 576 -png -singlefile "$base.pdf" "$base.p8"
  for i in s8 p8; do magick "$base.$i.png" -background white -flatten -alpha off -colorspace gray -blur 0x1 "$base.${i}b.png"; done
  if [ "$(magick identify -format '%wx%h' "$base.s8b.png")" != "$(magick identify -format '%wx%h' "$base.p8b.png")" ]; then
    echo "FAIL $name: the PDF's page is not the SVG's size"; failed=$((failed + 1)); continue
  fi
  differ=$(magick compare -metric AE -fuzz 25% "$base.s8b.png" "$base.p8b.png" null: 2>&1 | cut -d' ' -f1 || true)
  total=$(magick identify -format '%[fx:w*h]' "$base.s8b.png")
  ratio=$(awk -v d="$differ" -v t="$total" 'BEGIN { printf "%.5f", d / t }')
  verdict=$(awk -v r="$ratio" -v l="$limit" 'BEGIN { print (r <= l) ? "ok" : "FAIL" }')
  echo "$verdict $name: $ratio of $total pixels against $ref (limit $limit)"
  compared=$((compared + 1))
  [ "$verdict" = ok ] || failed=$((failed + 1))
done
echo "pdf-raster: $compared compared of $expected, $failed failed"
[ "$compared" -gt 0 ] && [ "$compared" -eq "$expected" ] && [ "$failed" -eq 0 ]

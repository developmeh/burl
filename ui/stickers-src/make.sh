#!/usr/bin/env bash
# Plan 1857 STAMPS-PICTURES S1d step 8: burl's bundled image stickers, drawn
# as SVG frames from the sheet Paul saw (stamp-stickers-sheet.svg,
# stamp-more-stickers.svg) and assembled into GIFs. 96 by 96, 8 frames each.
# Once-stickers (ship it, side eye, done) end on their resting frame; the
# others loop. Paul approved all six as drawn (plan 1857, 2026-11-27).
#
# Run from the repo root, and commit the GIFs and reference frames it
# writes. `--inputs-from .` takes the flake's nixpkgs, so oxipng is the
# version burl-golden-compressed checks with (10.1.1 here; plain
# nixpkgs#oxipng was 9.1.5, which can write other bytes):
#   nix shell --inputs-from . nixpkgs#librsvg nixpkgs#imagemagick nixpkgs#gawk nixpkgs#oxipng -c bash ui/stickers-src/make.sh
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
# Frames go to a temporary directory; the GIFs to the source tree, where
# `StickerPictures` embeds them at compile time.
F=$(mktemp -d); O=$D/../src/burl_ui/stickers
trap 'rm -rf "$F"' EXIT
mkdir -p "$O"
N=8
f() { awk "BEGIN { printf \"%.2f\", $* }"; }   # float arithmetic

svg() { # name index body
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 96 96">%s</svg>\n' "$3" \
    > "$F/$1-$2.svg"
}

FACE='<circle cx="48" cy="50" r="38" fill="#FFD23F" stroke="#D49A1E" stroke-width="3"/>'

# ship it: shakes on the pad, then lifts off and rests high, flame long.
for i in $(seq 0 7); do
  rise=$(f "(($i < 3) ? 0 : ($i - 2) * ($i - 2) * 0.8) - 10")
  shake=$(f "($i < 3) ? (($i % 2) ? 1.5 : -1.5) : 0")
  flame=$(f "8 + $i * 2.2")
  puff=$(f "($i < 2) ? 0 : 3 + $i * 1.4")
  svg shipit $i "
<g opacity=\"0.85\"><circle cx=\"$(f "40 - $puff")\" cy=\"86\" r=\"$(f "$puff * 0.9")\" fill=\"#D8D8D8\"/>
<circle cx=\"$(f "56 + $puff")\" cy=\"86\" r=\"$(f "$puff * 0.9")\" fill=\"#D8D8D8\"/></g>
<g transform=\"translate($shake $(f "0 - ($rise)"))\">
<path d=\"M42 66 L48 $(f "66 + $flame") L54 66 Z\" fill=\"#FF8C00\"/>
<path d=\"M45 66 L48 $(f "66 + $flame * 0.6") L51 66 Z\" fill=\"#FFD23F\"/>
<path d=\"M36 52 L26 70 L40 64 Z\" fill=\"#FF5D73\"/><path d=\"M60 52 L70 70 L56 64 Z\" fill=\"#FF5D73\"/>
<ellipse cx=\"48\" cy=\"42\" rx=\"12\" ry=\"28\" fill=\"#E8EFF7\" stroke=\"#8A9AAE\" stroke-width=\"2.5\"/>
<circle cx=\"48\" cy=\"36\" r=\"5.5\" fill=\"#3EC1D3\" stroke=\"#1E8A99\" stroke-width=\"2\"/></g>"
done

# side eye: pupils slide right, a brow drops; rests there.
for i in $(seq 0 7); do
  t=$(f "($i > 5 ? 5 : $i) / 5")
  dx=$(f "$t * 6")
  brow=$(f "$t * 5")
  svg sideeye $i "$FACE
<ellipse cx=\"35\" cy=\"44\" rx=\"10\" ry=\"8\" fill=\"#fff\" stroke=\"#8A5A12\" stroke-width=\"2\"/>
<ellipse cx=\"61\" cy=\"44\" rx=\"10\" ry=\"8\" fill=\"#fff\" stroke=\"#8A5A12\" stroke-width=\"2\"/>
<circle cx=\"$(f "35 + $dx")\" cy=\"45\" r=\"4.5\" fill=\"#222\"/>
<circle cx=\"$(f "61 + $dx")\" cy=\"45\" r=\"4.5\" fill=\"#222\"/>
<path d=\"M24 $(f "33 + $brow") L45 $(f "32 + $brow * 0.4")\" stroke=\"#8A5A12\" stroke-width=\"3\" stroke-linecap=\"round\"/>
<path d=\"M51 31 L72 30\" stroke=\"#8A5A12\" stroke-width=\"3\" stroke-linecap=\"round\"/>
<path d=\"M37 68 L60 $(f "68 - $t * 2")\" stroke=\"#8A4B12\" stroke-width=\"3.5\" stroke-linecap=\"round\"/>"
done

# done: the disc pops in past full size and settles; the tick draws itself.
scales=(0.25 0.7 1.08 1.0 1.0 1.0 1.0 1.0)
ticks=(0 0 0 0.25 0.55 0.85 1 1)
for i in $(seq 0 7); do
  s=${scales[$i]}; k=${ticks[$i]}
  svg done $i "<g transform=\"translate(48 48) scale($s) translate(-48 -48)\">
<circle cx=\"48\" cy=\"48\" r=\"38\" fill=\"#34C759\" stroke=\"#1F8A3B\" stroke-width=\"3.5\"/>
<path d=\"M30 49 L43 62 L67 34\" fill=\"none\" stroke=\"#fff\" stroke-width=\"9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"
 pathLength=\"1\" stroke-dasharray=\"$k 1\" $( [ "$k" = 0 ] && echo 'stroke-opacity="0"')/></g>"
done

# coffee: steam rises and fades, over and over.
for i in $(seq 0 7); do
  steam=""
  for w in 0 1 2; do
    p=$(f "(($i + $w * 2.67) % 8) / 8")
    y=$(f "34 - $p * 26")
    op=$(f "(1 - $p) * 0.9")
    x=$(f "36 + $w * 10")
    steam+="<path d=\"M$x $(f "$y + 10") q-4 -5 0 -10 q4 -5 0 -10\" fill=\"none\" stroke=\"#9A9A9A\" stroke-width=\"3\" stroke-linecap=\"round\" opacity=\"$op\"/>"
  done
  svg coffee $i "$steam
<path d=\"M66 52 q14 0 14 10 q0 10 -15 10\" fill=\"none\" stroke=\"#6B4A2B\" stroke-width=\"4\"/>
<path d=\"M24 40 L70 40 L66 82 Q47 88 28 82 Z\" fill=\"#fff\" stroke=\"#6B4A2B\" stroke-width=\"4\" stroke-linejoin=\"round\"/>
<rect x=\"28\" y=\"45\" width=\"38\" height=\"9\" fill=\"#8B5A2B\"/>"
done

# zzz: two z's drift up and away from a sleeping face, over and over.
for i in $(seq 0 7); do
  zs=""
  for z in 0 1; do
    p=$(f "(($i + $z * 4) % 8) / 8")
    zs+="<text x=\"$(f "60 + $p * 18")\" y=\"$(f "40 - $p * 30")\" font-family=\"DejaVu Sans, sans-serif\" font-weight=\"bold\" font-size=\"$(f "12 + $p * 10")\" fill=\"#6A5ACD\" opacity=\"$(f "1 - $p * 0.7")\">z</text>"
  done
  mouth=$(f "3 + (($i % 4) < 2 ? ($i % 4) : 4 - ($i % 4)) * 1.2")
  svg zzz $i "$FACE
<path d=\"M26 48 q8 6 16 0\" fill=\"none\" stroke=\"#8A5A12\" stroke-width=\"3\" stroke-linecap=\"round\"/>
<path d=\"M52 48 q8 6 16 0\" fill=\"none\" stroke=\"#8A5A12\" stroke-width=\"3\" stroke-linecap=\"round\"/>
<ellipse cx=\"47\" cy=\"68\" rx=\"$(f "$mouth * 0.9")\" ry=\"$mouth\" fill=\"#8A4B12\"/>$zs"
done

# all fine: a smiling mug, calm, while the flames behind it lick, over and
# over. The words are the sticker's caption, drawn by burl, not in the GIF.
for i in $(seq 0 7); do
  a=$(f "sin($i * 3.14159 / 4) * 5")
  b=$(f "cos($i * 3.14159 / 4) * 5")
  svg allfine $i "<g transform=\"translate(0 -5)\">
<path d=\"M10 86 C6 60 18 46 22 $(f "26 + $a") C28 38 32 40 36 $(f "22 + $b") C42 36 48 36 52 $(f "18 - $a") C58 34 64 36 68 $(f "24 + $b") C74 40 84 58 88 86 Z\" fill=\"#FFA53D\"/>
<path d=\"M18 86 C16 70 24 62 28 $(f "48 + $b") C34 58 40 58 46 $(f "44 - $a") C52 58 60 58 64 $(f "46 + $a") C70 60 78 72 80 86 Z\" fill=\"#FFD23F\" opacity=\"0.8\"/>
<path d=\"M64 54 q16 0 16 12 q0 12 -16 12\" fill=\"none\" stroke=\"#6B4A2B\" stroke-width=\"4.5\"/>
<rect x=\"28\" y=\"46\" width=\"38\" height=\"38\" rx=\"7\" fill=\"#fff\" stroke=\"#6B4A2B\" stroke-width=\"4.5\"/>
<circle cx=\"40\" cy=\"60\" r=\"3\" fill=\"#222\"/><circle cx=\"54\" cy=\"60\" r=\"3\" fill=\"#222\"/>
<path d=\"M38 70 q9 7 18 0\" fill=\"none\" stroke=\"#222\" stroke-width=\"3\" stroke-linecap=\"round\"/></g>"
done

# Rasterize, and assemble. Delays in hundredths: once-stickers 8 a frame
# (they rest on the last frame by the clock, not by a long delay); loops 12.
# Every frame is whole and disposed to background, with no `-layers
# Optimize`: an optimized GIF uses "restore to previous" frames, which the
# stb_image in raylib 6.0 decodes from outside its buffer and which stb
# v2.34 still restores wrongly after a "restore to background" frame
# (measured 2026-11-27 against ImageMagick's coalesce). Whole frames decode
# the same in every decoder.
for name in shipit sideeye done coffee zzz allfine; do
  for i in $(seq 0 7); do rsvg-convert -w 96 -h 96 "$F/$name-$i.svg" -o "$F/$name-$i.png"; done
  case $name in shipit | sideeye | done) delay=8 ;; *) delay=12 ;; esac
  magick -delay $delay -dispose Background $(for i in $(seq 0 7); do echo "$F/$name-$i.png"; done) \
    -channel A -threshold 50% +channel -loop 0 "$O/$name.gif"
  # The reference frames ui/spec/gif_decode_spec.cr compares raylib's decode
  # with: ImageMagick's composite of each frame.
  rm -f "$D/../spec/gif/$name-ref-"*.png
  magick "$O/$name.gif" -coalesce "$D/../spec/gif/$name-ref-%d.png"
  # Stored as every golden is (burl-golden-compressed): losslessly, so
  # the spec compares the same pixels.
  bash "$D/../spec/render/golden-compress.sh" compress "$D/../spec/gif/$name-ref-"*.png
done
for g in "$O"/*.gif; do
  printf '%s %s bytes, %s frames, delays %s\n' "$(basename "$g")" "$(stat -c %s "$g")" \
    "$(magick identify "$g" | wc -l)" "$(magick identify -format '%T ' "$g")"
done

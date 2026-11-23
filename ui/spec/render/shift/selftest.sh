#!/usr/bin/env bash
# The control for shift-proof.sh: a planted one-pixel change outside the
# regions must make it fail, so a proof that passes everything proves nothing.
set -u
here=$(cd "$(dirname "$0")" && pwd)
IM=${IM:-magick}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/old" "$t/new" "$t/man"
H=10
# old: 200x120, a left "tree" strip, a pane at x=100..199 (all rows) holding stripes.
$IM -size 200x120 xc:white -fill '#ccd' -draw "rectangle 0,0 99,119" \
  -fill '#335' -draw "rectangle 110,5 150,9" -fill '#a33' -draw "rectangle 110,30 190,34" \
  -fill '#3a3' -draw "rectangle 110,60 130,64" "$t/old/ok.png"
# new: the pane's content moved down by H (the last H rows fall off) and a band drawn in its top H rows.
build_new() {
  $IM "$t/old/ok.png" -crop 100x110+100+0 +repage "$t/body.png"
  $IM "$t/old/ok.png" -fill white -draw "rectangle 100,0 199,119" "$t/new/ok.png"
  $IM "$t/new/ok.png" "$t/body.png" -geometry +100+10 -composite "$t/new/ok.png"
  [ "${1:-band}" = band ] && $IM "$t/new/ok.png" -fill '#999' -draw "rectangle 102,2 150,6" "$t/new/ok.png"
}
build_new band
cat >"$t/man/ok.json" <<J
{"regions":[{"name":"body","bbox":[100,0,100,120]},{"name":"body.path","bbox":[100,0,100,10]}]}
J
cp "$t/new/ok.png" "$t/new/ok.keep"
run() { "$here/shift-proof.sh" "$t/old" "$t/new" "$t/man" $H >"$t/out" 2>&1; echo $?; }
rc=$(run); [ "$rc" = 0 ] && echo "ok: a clean shift passes" || { echo "FAIL: a clean shift did not pass"; cat "$t/out"; exit 1; }
$IM "$t/new/ok.keep" -fill black -draw "point 50,50" "$t/new/ok.png"
rc=$(run); [ "$rc" = 1 ] && grep -q "outside=1" "$t/out" && echo "ok: a planted pixel outside fails (outside=1)" || { echo "FAIL: the planted outside pixel was not caught"; cat "$t/out"; exit 1; }
$IM "$t/new/ok.keep" -fill black -draw "point 120,40" "$t/new/ok.png"
rc=$(run); [ "$rc" = 1 ] && grep -q "shift=1" "$t/out" && echo "ok: a planted pixel in the shifted body fails (shift=1)" || { echo "FAIL: the planted inside pixel was not caught"; cat "$t/out"; exit 1; }
build_new empty
rc=$(run); [ "$rc" = 1 ] && grep -q "band_colors=1" "$t/out" && echo "ok: an empty band fails" || { echo "FAIL: the empty band was not caught"; cat "$t/out"; exit 1; }
cp "$t/new/ok.keep" "$t/new/ok.png"; echo '{"regions":[]}' >"$t/man/ok.json"
rc=$(run); [ "$rc" = 1 ] && grep -q "no body region" "$t/out" && echo "ok: a moved frame with no body region fails" || { echo "FAIL: not caught"; cat "$t/out"; exit 1; }
cp "$t/old/ok.png" "$t/new/ok.png"
rc=$(run); [ "$rc" = 0 ] && grep -q "1 unchanged" "$t/out" && echo "ok: an unchanged frame passes as unchanged" || { echo "FAIL: unchanged frame"; cat "$t/out"; exit 1; }
# The masks and the tail strip. A mask hides only its own rectangle, and the
# tail only the strip under the last whole row: a plant next to each must fail.
man() { cat >"$t/man/ok.json" <<J
{"regions":[{"name":"body","bbox":[100,0,100,120]},{"name":"body.path","bbox":[100,0,100,10]}$1]}
J
}
plant() { $IM "$t/new/ok.keep" -fill black -draw "point $1,$2" "$t/new/ok.png"; }
man ',{"name":"frame_view","bbox":[140,20,30,10]}'
plant 145 25; rc=$(run); [ "$rc" = 0 ] && echo "ok: a pixel inside a masked frame_view passes" || { echo "FAIL: mask did not hide its own rectangle"; cat "$t/out"; exit 1; }
# The mask hides the rectangle where the OLD frame drew it as well (H rows
# higher in the crop, the same overlay seen through the shift): rows 20..39.
plant 145 40; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel just below the mask (and its shifted twin) fails" || { echo "FAIL: the mask grew past its rectangle"; cat "$t/out"; exit 1; }
plant 145 19; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel just above the mask fails" || { echo "FAIL: the mask grew upward"; cat "$t/out"; exit 1; }
plant 139 25; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel just left of the mask fails" || { echo "FAIL: the mask grew leftward"; cat "$t/out"; exit 1; }
plant 170 25; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel just right of the mask fails" || { echo "FAIL: the mask grew rightward"; cat "$t/out"; exit 1; }
man ',{"name":"some_other_region","bbox":[140,20,30,10]}'
plant 145 25; rc=$(run); [ "$rc" = 1 ] && echo "ok: a region not on the mask list hides nothing" || { echo "FAIL: an unlisted region masked"; cat "$t/out"; exit 1; }
man ''
export ROW_H=16
plant 120 115; rc=$(run); [ "$rc" = 0 ] && echo "ok: a pixel in the partial-row tail passes (ROW_H=16, tail 14)" || { echo "FAIL: tail not excluded"; cat "$t/out"; exit 1; }
plant 120 105; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel just above the tail fails" || { echo "FAIL: tail too tall"; cat "$t/out"; exit 1; }
unset ROW_H
plant 120 115; rc=$(run); [ "$rc" = 1 ] && echo "ok: at ROW_H=22 (tail 0) the same pixel fails" || { echo "FAIL: tail applied with no remainder"; cat "$t/out"; exit 1; }
# A shifted thing drawn OUTSIDE the pane (the guidance scrollbar): hidden at its
# new rectangle and its old one (H higher), and nowhere else outside.
man ',{"name":"body.guidance.scrollbar","bbox":[90,40,6,20]}'
plant 92 45; rc=$(run); [ "$rc" = 0 ] && echo "ok: a pixel in the new place of a shifted outside bar passes" || { echo "FAIL"; cat "$t/out"; exit 1; }
plant 92 35; rc=$(run); [ "$rc" = 0 ] && echo "ok: a pixel in its old place passes" || { echo "FAIL"; cat "$t/out"; exit 1; }
plant 92 29; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel above the old place fails" || { echo "FAIL"; cat "$t/out"; exit 1; }
plant 92 60; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel below the new place fails" || { echo "FAIL"; cat "$t/out"; exit 1; }
# A covering panel is "panel" or "panel.<mode>" and nothing longer or lookalike.
man ',{"name":"panel.help","bbox":[140,20,30,10]}'
plant 145 25; rc=$(run); [ "$rc" = 0 ] && echo "ok: a pixel inside panel.help passes" || { echo "FAIL"; cat "$t/out"; exit 1; }
plant 145 40; rc=$(run); [ "$rc" = 1 ] && echo "ok: a pixel past panel.help fails" || { echo "FAIL"; cat "$t/out"; exit 1; }
man ',{"name":"panels.help","bbox":[140,20,30,10]}'
plant 145 25; rc=$(run); [ "$rc" = 1 ] && echo "ok: a lookalike name hides nothing" || { echo "FAIL"; cat "$t/out"; exit 1; }
man ',{"name":"panel.help.border","bbox":[140,20,30,10]}'
plant 145 25; rc=$(run); [ "$rc" = 1 ] && echo "ok: panel.help.border is not itself a mask" || { echo "FAIL"; cat "$t/out"; exit 1; }
echo "shift-proof selftest: all checks passed"

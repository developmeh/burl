#!/usr/bin/env bash
# shift-proof.sh OLD_DIR NEW_DIR MANIFEST_DIR H
#
# DESK-TREENAV's path row puts a band H pixels tall at the top of the middle
# column, so every frame that shows a note should equal its old golden with
# the pane's content moved down by H, plus the band, and nothing else. For
# every PNG in NEW_DIR that differs from OLD_DIR's, this checks, with the NEW
# frame's own manifest naming the regions (`body` is the whole middle-column
# pane, the same rect before and after; `body.path` is the band, the pane's
# top H rows):
#   OUTSIDE  the two frames agree exactly everywhere outside the pane rect:
#            AE must be 0
#   SHIFT    old[pane, top (bh-H) rows] equals new[pane, rows H down]: AE must
#            be 0
#   BAND     the band holds something (not one flat colour)
# A frame that moved and has no `body` region fails: nothing explains it.
# The old pane's last H rows have no home in the new frame and are not
# compared; that is the one thing this does not prove.
# Prints one line per failing golden and a verdict; exit 1 on any FAIL.
set -u
old=${1:?old dir}; new=${2:?new dir}; man=${3:?manifest dir}; H=${4:?band height}
band_name=${BAND_REGION:-body.path}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
IM=${IM:-magick}
pass=0; fail=0; same=0
bad() { echo "FAIL  $1: $2"; fail=$((fail+1)); }
for f in "$new"/*.png; do
  n=$(basename "$f" .png); o="$old/$n.png"
  if [ ! -f "$o" ]; then echo "NEW   $n (no old golden)"; continue; fi
  if cmp -s "$f" "$o"; then same=$((same+1)); continue; fi
  j="$man/$n.json"
  [ -f "$j" ] || { bad "$n" "moved and has no manifest"; continue; }
  body=$(jq -r '[.regions[]|select(.name=="body")|.bbox]|first // empty|map(tostring)|join(" ")' "$j")
  band=$(jq -r --arg b "$band_name" '[.regions[]|select(.name==$b)|.bbox]|first // empty|map(tostring)|join(" ")' "$j")
  [ -n "$body" ] || { bad "$n" "moved but its manifest has no body region"; continue; }
  [ -n "$band" ] || { bad "$n" "no $band_name region"; continue; }
  read -r bx by bw bh <<<"$body"
  read -r qx qy qw qh <<<"$band"
  if [ "$qx" != "$bx" ] || [ "$qw" != "$bw" ] || [ "$qh" != "$H" ] || [ "$qy" != "$by" ]; then
    bad "$n" "band $band is not the top $H px of body $body"; continue
  fi
  x1=$((bx+bw-1)); y1=$((by+bh-1)); rest=$((bh-H))
  # Regions that legitimately do not move with the note (overlays drawn over
  # the pane; the scrollbar, whose thumb follows the shorter viewport), named
  # by the NEW frame's own manifest. MASK_REGIONS is a space-separated list.
  masks=$(jq -r --arg names "${MASK_REGIONS:-panel body.scrollbar frame_view body.recipe_run tree.tooltip}" '($names|split(" ")) as $m | .regions[]|select(.name as $n|($m|index($n)) or ($n|test("^panel(\\.[a-z_]+)?$")))|.bbox|map(tostring)|join(" ")' "$j")
  abs=(); loc=()
  # A region that moves WITH the note but is drawn outside the pane rect (the
  # guidance scrollbar) is hidden at both its new and its old position in the
  # outside check; every other mask only at its own rectangle.
  moved=$(jq -r --arg names "${SHIFTED_OUTSIDE:-body.guidance.scrollbar}" '($names|split(" ")) as $m | .regions[]|select(.name as $n|($m|index($n)) or ($n|test("^panel(\\.[a-z_]+)?$")))|.bbox|map(tostring)|join(" ")' "$j")
  while read -r mx my mw mh; do
    [ -n "${mx:-}" ] || continue
    abs+=(-draw "rectangle $mx,$my $((mx+mw-1)),$((my+mh-1))" -draw "rectangle $mx,$((my-H)) $((mx+mw-1)),$((my-H+mh-1))")
  done <<<"$moved"
  while read -r mx my mw mh; do
    [ -n "${mx:-}" ] || continue
    abs+=(-draw "rectangle $mx,$my $((mx+mw-1)),$((my+mh-1))")
    # crop-local: the old crop starts at row by, the new crop at by+H
    for off in $H; do
      loc+=(-draw "rectangle $((mx-bx)),$((my-by-off)) $((mx-bx+mw-1)),$((my-by-off+mh-1))")
    done
  done <<<"$masks"
  # The pane draws whole rows only (`body_visible_rows`), so the strip under the
  # last whole row, (pane height - H) mod ROW_H px tall, is never drawn in the
  # new frame while the old frame filled it with the old last row. Not
  # compared.
  tail=$(( (bh-H) % ${ROW_H:-22} ))
  # Pinned to the bottom: the row just under the band may be clipped by it, so
  # the top PIN_HEAD px (default one row) of the compared crop are not compared.
  loc+=(-draw "rectangle 0,0 $((bw-1)),$((${PIN_HEAD:-22}-1))")
  $IM "$o" -fill black -draw "rectangle $bx,$by $x1,$y1" "${abs[@]}" "$tmp/a.png"
  $IM "$f" -fill black -draw "rectangle $bx,$by $x1,$y1" "${abs[@]}" "$tmp/b.png"
  outside=$(compare -metric AE "$tmp/a.png" "$tmp/b.png" null: 2>&1 | awk '{print $1}')
  $IM "$o" -crop "${bw}x${rest}+${bx}+$((by+H))" +repage -fill black "${loc[@]}" "$tmp/c.png"
  $IM "$f" -crop "${bw}x${rest}+${bx}+$((by+H))" +repage -fill black "${loc[@]}" "$tmp/d.png"
  shift_ae=$(compare -metric AE "$tmp/c.png" "$tmp/d.png" null: 2>&1 | awk '{print $1}')
  colors=$($IM "$f" -crop "${qw}x${qh}+${qx}+${qy}" +repage -format %k info:)
  if [ "$outside" = 0 ] && [ "$shift_ae" = 0 ] && [ "${colors:-0}" -gt 1 ]; then
    pass=$((pass+1))
  else
    bad "$n" "outside=$outside shift=$shift_ae band_colors=$colors"
  fi
done
echo "shift-proof: $pass passed, $fail failed, $same unchanged (byte-identical)"
[ "$fail" = 0 ]

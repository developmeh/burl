#!/usr/bin/env bash
# realdisplay: case
# Plan 285 D1 (note 1496), Paul's rulings on REVIEW 1539: after Escape out
# of the editor the reading caret stays drawn, dimmed, where the editor's
# caret was. Real clicks and keys, and a real second writer on the file
# (`rd_sql_write`) putting lines above the dimmed caret.
#
# Every expected value below was written before the first run, from the
# frames on 1539 and the 1523 runner's traces (lane-readkept, todo 1551):
# the dimmed caret is the live caret's 1x22 bar at (426,648) on line 30, in
# Chrome.selection_dim (200,200,200), against the live caret's (130,130,130).
# Pixels are read at the bar's top row, (426,648): one row lower, (426,658),
# the "L" beside it leaves an anti-aliased (242,242,242) with no caret drawn
# at all, which is what the first run measured.
#
# The world is caretbounce-gesture.sh's: 'Getting started' as 60 one-row
# list items, `- Line N.`, ids 00000000000000000000000000dd00NN. The caret
# fields come off `BURL_UI_CARET_TRACE`, one line per frame; the pixels off
# a capture of the window.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
trace=$cfg/trace.jsonl
seed() {
  echo "DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  echo "DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  local i=0 n
  for n in $(seq 1 60); do
    i=$((i + 1)); [ $((i % 10)) -eq 0 ] && i=$((i + 1))
    printf "INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b%03d', '- Line %d.', '00000000000000000000000000dd%04d')\n" $i $n $n
  done
  echo "UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'"
}
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(seed)"; export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all,down"
export BURL_UI_CARET_TRACE=$trace
export RD_WINDOW=1280x800
L=00000000000000000000000000dd00

# The last traced frame's field, read without jq (not in this shell); empty
# when the frame did not report it.
traced() { tail -1 "$trace" | sed -n "s/.*\"$1\":\"\{0,1\}\([^\",}]*\).*/\1/p"; }
# Waits until the trace's field reads `want`, or 10 s; then the checks read it.
wait_traced() { # field want
  local _
  for _ in $(seq 1 100); do [ "$(traced "$1")" = "$2" ] && return 0; sleep 0.1; done
  return 1
}
# The colour of one pixel of a fresh capture, as `r,g,b`.
pixel() { # name x y
  rd_shot "$1"
  magick "$RD_WORK/$1.png" -format "%[fx:int(255*p{$2,$3}.r)],%[fx:int(255*p{$2,$3}.g)],%[fx:int(255*p{$2,$3}.b)]" info:
}
# Three rows inserted after line 2 by the second writer, ids ee<tag>NN.
write_above() { # tag
  local vals="" k
  for k in 1 2 3; do
    vals="$vals,((SELECT id FROM notes WHERE title = 'Getting started'), 'b002$1$k', '- Written by another writer $1$k.', '000000000000000000000000ee$1$(printf %04d $k)')"
  done
  rd_sql_write "INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ${vals#,}"
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_sql_write "SELECT 1" # the writer, started at top level (lib.sh)
rd_check_eq "the seed fired: Getting started is open, 60 lines" "60 Tree" "$(traced lines) $(traced mode)"

# 1. A click on line 30, Enter, Escape: D1-2.
rd_click 430 659
wait_traced read_line_id "${L}30"
rd_check_eq "a click puts the live caret on line 30, at y 648" "${L}30 648" "$(traced read_line_id) $(traced read_y)"
# The absence control for the pixel checks below: the LIVE caret's grey.
rd_check_eq "the live caret is painted (130,130,130)" "130,130,130" "$(pixel live 426 648)"
rd_key Return
wait_traced mode EditBody
rd_check_eq "Enter opens the editor on line 30" "${L}30 EditBody" "$(traced src_line_id) $(traced mode)"
rd_key Escape
wait_traced mode Tree
rd_check_eq "Escape: the tree has the keys, and no live caret" "Tree " "$(traced mode) $(traced read_line_id)"
rd_check_eq "the dimmed caret is kept on line 30, painted at y 648" "${L}30 648" "$(traced kept_line_id) $(traced kept_y)"
rd_check_eq "it is painted (200,200,200), dimmer than the live caret" "200,200,200" "$(pixel dimmed 426 648)"

# 2. Three lines written above while it is dimmed: D1-4 (Q4).
write_above 1
wait_traced lines 63
rd_check_eq "the app adopted the outside write (63 lines)" 63 "$(traced lines)"
rd_check_eq "the dimmed caret is still on line 30, still at y 648, the view scrolled 3" "${L}30 648 3" "$(traced kept_line_id) $(traced kept_y) $(traced scroll)"
rd_check_eq "and still painted (200,200,200) there" "200,200,200" "$(pixel written 426 648)"

# 3. Ctrl+E picks it up: D1-3 (Q2).
rd_chord ctrl e
wait_traced mode EditBody
rd_check_eq "Ctrl+E opens the editor on line 30, at y 648" "${L}30 648 EditBody" "$(traced src_line_id) $(traced src_y) $(traced mode)"
rd_check_eq "and the dimmed caret is gone" "" "$(traced kept_line_id)"

# 4. Escape again, then a click far from line 30 (Paul's click answer):
# the live caret goes under the click, on line 6 (row 8 since the write).
rd_key Escape
wait_traced mode Tree
rd_check_eq "Escape keeps it on line 30 again" "${L}30" "$(traced kept_line_id)"
rd_click 430 120
wait_traced read_line_id "${L}06"
rd_check_eq "the click puts the live caret on line 6" "${L}06" "$(traced read_line_id)"
rd_check_eq "and clears the dimmed caret" "" "$(traced kept_line_id)"
rd_key Escape
wait_traced read_line_id ""
rd_check_eq "Escape from the reading view does not bring it back" " " "$(traced read_line_id) $(traced kept_line_id)"
rd_check_eq "nothing is painted where it stood" "245,245,245" "$(pixel blurred 426 648)"

# 5. Another note and back: D1-5 (Q3). Ctrl+E then Escape keeps the
# editor's line 30 first.
rd_chord ctrl e
wait_traced mode EditBody
rd_key Escape
wait_traced mode Tree
rd_check_eq "kept again before the round trip" "${L}30" "$(traced kept_line_id)"
rd_key Down
rd_key Up
wait_traced lines 63
rd_check_eq "back on Getting started" 63 "$(traced lines)"
rd_check_eq "coming back shows no dimmed caret" "" "$(traced kept_line_id)"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# A table's column is dragged by pressing its name, and the note's text
# follows (plan 1009, TABLE-DRAG, REVIEW 1849 option B). Run it with
# `just realdisplay`.
#
# Why a real pointer: the render scenarios and `table_column_drag_app_spec`
# reach the drag through script steps and a seam that takes the buttons as
# arguments. Neither presses a real mouse, so neither can see that the press
# arms the gesture, that the click it replaces still reaches the editor, or
# that Esc and Ctrl+Z work from the keyboard raylib reads.
#
# One window at 1280x800, the size the frames and goldens are drawn at, on
# the seeded note "Examples": a four-column table (Version, Status, Owner,
# Due) at the positions below. The verdict for each gesture is read from the
# database, never off the screen: the note's table lines, in order, joined
# with `~`. The screen adds a pixel count where the gesture is visible.
#
# Cases, in the order they run (the sort goes last, because it changes how
# the table is drawn and there is no gesture here that undoes it):
#   0  controls: geometry asserted, no input leaves the table as it was
#   2  press and release without moving: the name opens, nothing is written
#   4  Esc in the middle of a drag: nothing is written
#   1  press, move past the threshold, drop before Status: the text moves
#   5  Ctrl+Z after the drop: the text is back
#   3  a click on ^ still sorts, and writes nothing
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export RD_WINDOW=1280x800

# The seed: select "Examples", paste the table, leave the editor. The same
# steps the render scenarios use.
export BURL_UI_SCRIPT='expand-all,down,down,edit-body,clipboard:# Release tracker\n\n| Version | Status | Owner | Due |\n| --- | --- | --- | --- |\n| v1.69.0 | open | burl-fb | 2026-11-07 |\n| v1.68.1 | done | Paul | 2026-11-01 |\n| tables | open | lane-tbl | 2026-11-14 |\n| boards | blocked | lane-brd | 2026-11-21 |\n,paste,escape'

# Header cells' names, at the table's header line (y). X: Status's name and
# Due's name; the slot before Status is the pointer over Status's left half.
HEAD_Y=106
STATUS_X=545
DUE_X=745
UP_X=787
# The table, rows and all, for the screen's before-and-after.
TABLE_CROP=440x140+410+90

X() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" "$@"; }

# The table's lines in the note, in order, joined with `~`.
table() {
  rd_sql "SELECT group_concat(text, '~') FROM (SELECT text FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples') AND text LIKE '|%' ORDER BY ordinal)"
}

# Pixels that differ inside the table's crop between two shots.
region_diff() { # a, b
  convert "$RD_WORK/$1.png" -crop "$TABLE_CROP" +repage "$RD_WORK/$1.crop.png"
  convert "$RD_WORK/$2.png" -crop "$TABLE_CROP" +repage "$RD_WORK/$2.crop.png"
  compare -metric AE "$RD_WORK/$1.crop.png" "$RD_WORK/$2.crop.png" null: 2>&1 | head -1 | awk '{print $1}'
}

# Pixels in a crop that are not the pane's background, the ruler for "the
# ink the geometry says is there": a header name.
ink() { # shot, crop
  convert "$RD_WORK/$1.png" -crop "$2" +repage -fuzz 3% -fill black +opaque '#f4f4f4' -fill white -opaque '#f4f4f4' txt:- 2>/dev/null \
    | awk '/srgb\(0,0,0\)|black/ { n++ } END { print n + 0 }'
}

# A count that must exceed a floor: the gesture is visible on screen.
check_gt() { # description, actual, floor
  local verdict=PASS
  [ "$2" -gt "$3" ] 2>/dev/null || { verdict=FAIL; RD_RC=1; }
  printf '  %-4s %-56s %s (want > %s)\n' "$verdict" "$1" "$2" "$3"
}

# Moves the held pointer from x=$1 to x=$2 along the header row, 3 px a
# step and about two frames a step, so every frame between sees it.
sweep() { # from, to
  local x=$1 step=3
  [ "$1" -gt "$2" ] && step=-3
  while { [ "$step" -gt 0 ] && [ "$x" -le "$2" ]; } || { [ "$step" -lt 0 ] && [ "$x" -ge "$2" ]; }; do
    X mousemove --window "$RD_WIN" "$x" "$HEAD_Y"
    sleep 0.03
    x=$((x + step))
  done
}

press()   { X mousemove --sync --window "$RD_WIN" "$1" "$HEAD_Y"; sleep 0.1; X mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"; }
release() { X mouseup --window "$RD_WIN" 1; sleep 0.6; }

rd_start

# --- 0. controls: geometry before the first click, and an absence ------
geom="$(X getwindowgeometry "$RD_WIN" 2>/dev/null | awk '/Geometry/ {print $2}')"
rd_check_eq "window geometry, asserted before any click" "1280x800" "$geom"
[ "$geom" = "1280x800" ] || rd_die "window is $geom, not 1280x800: every coordinate below would land somewhere else"

ORIG='| Version | Status | Owner | Due |~| --- | --- | --- | --- |~| v1.69.0 | open | burl-fb | 2026-11-07 |~| v1.68.1 | done | Paul | 2026-11-01 |~| tables | open | lane-tbl | 2026-11-14 |~| boards | blocked | lane-brd | 2026-11-21 |'
got="$(rd_sql_until "SELECT group_concat(text, '~') FROM (SELECT text FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples') AND text LIKE '|%' ORDER BY ordinal)" "$ORIG" 15)"
rd_check_eq "the seeded table is in the database, as the geometry assumes" "$ORIG" "$got"
[ "$got" = "$ORIG" ] || rd_die "the seed did not land, so every gesture below would be read against nothing"

rd_shot base
due_ink="$(ink base 60x20+729+97)"
rd_note "geometry: Due's name has $due_ink ink pixels at 729,97 (want > 30, or the header is not where it is assumed)"
[ "$due_ink" -gt 30 ] || rd_die "no header ink where Due's name should be: the table is not at the assumed position"

sleep 3
rd_shot idle
rd_check_eq "CONTROL no input for 3 s: the table's pixels that moved" "0" "$(region_diff base idle)"
rd_check_eq "CONTROL no input for 3 s: the table's text" "$ORIG" "$(table)"

# --- 2. press and release without moving ------------------------------
press "$STATUS_X"
release
rd_shot edit
moved="$(region_diff base edit)"
check_gt "2: Status's name opens for editing, pixels that moved" "$moved" 100
rd_check_eq "2: nothing is written, the table's text" "$ORIG" "$(table)"
rd_key Escape
rd_shot edit_gone
rd_check_eq "2: Esc closes the edit, the table's pixels that differ from before" "0" "$(region_diff base edit_gone)"

# --- 4. Esc in the middle of a drag -----------------------------------
press "$DUE_X"
sweep "$DUE_X" "$STATUS_X"
sleep 0.4
rd_shot mid_esc
moved="$(region_diff base mid_esc)"
check_gt "4: the drag is drawn before Esc, pixels that moved" "$moved" 1000
rd_key Escape
rd_shot after_esc
rd_check_eq "4: Esc ends the drag, the table's pixels that differ" "0" "$(region_diff base after_esc)"
release
sleep 1
rd_check_eq "4: nothing is written after the release" "$ORIG" "$(table)"

# --- 1. press, move past the threshold, drop before Status ------------
press "$DUE_X"
sweep "$DUE_X" "$STATUS_X"
sleep 0.4
rd_shot mid_drag
moved="$(region_diff base mid_drag)"
check_gt "1: the drag is drawn, pixels that moved" "$moved" 1000
rd_check_eq "1: nothing is written until the drop" "$ORIG" "$(table)"
release
MOVED='| Version | Due | Status | Owner |~| --- | --- | --- | --- |~| v1.69.0 | 2026-11-07 | open | burl-fb |~| v1.68.1 | 2026-11-01 | done | Paul |~| tables | 2026-11-14 | open | lane-tbl |~| boards | 2026-11-21 | blocked | lane-brd |'
got="$(rd_sql_until "SELECT group_concat(text, '~') FROM (SELECT text FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples') AND text LIKE '|%' ORDER BY ordinal)" "$MOVED" 15)"
rd_check_eq "1: the drop moved Due before Status on every line" "$MOVED" "$got"

# --- 5. Ctrl+Z after the drop -----------------------------------------
rd_chord ctrl z
got="$(rd_sql_until "SELECT group_concat(text, '~') FROM (SELECT text FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples') AND text LIKE '|%' ORDER BY ordinal)" "$ORIG" 15)"
rd_check_eq "5: Ctrl+Z restored the original order" "$ORIG" "$got"

# --- 3. a click on ^ still sorts --------------------------------------
rd_shot before_sort
rd_click "$UP_X" "$HEAD_Y"
rd_shot sorted
moved="$(region_diff before_sort sorted)"
check_gt "3: a click on Due's ^ sorts the rows, pixels that moved" "$moved" 200
sleep 1
rd_check_eq "3: sorting writes nothing, the table's text" "$ORIG" "$(table)"

echo
[ "$RD_RC" -eq 0 ] && echo "table-column-drag-gesture: all cases passed" || echo "table-column-drag-gesture: FAILED"
exit "$RD_RC"

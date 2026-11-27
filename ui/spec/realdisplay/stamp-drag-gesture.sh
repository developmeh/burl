#!/usr/bin/env bash
# realdisplay: case
# A sticker is pinned by dragging its tile out of the stamp panel, moved by
# dragging it, and removed by its x (plan 1857, ADR-0062 design F; Paul,
# 2026-11-27, items 1 and 2 A, and the coordinator's rulings a and d).
# Run it with `just realdisplay`.
#
# Why a real pointer: the render scenarios reach the drag through script
# steps that hold a drag until `stamp-release`, because the harness has no
# button to hold. Only a real pointer can show that a press on a tile arms
# the drag, that letting the button go ends it, and that a press on a
# pinned sticker is the sticker's and not the note's.
#
# One window at 1280x800, the size the frames and goldens are drawn at, on
# the seeded note "A nested note", with burl's four stickers in the file and
# shaders enabled. Every verdict is read from the database (`stamps`,
# `stamp_removals`), never off the screen; the screen adds a pixel count
# where the gesture should be visible.
#
# Cases, in the order they run:
#   0  controls: geometry asserted, and no input for 3 s writes no stamp
#   1  the "+ stamp" button shows only on hover (item 3 B) and opens the panel
#   2  a tile dragged and let go on the panel writes nothing (ruling a)
#   3  a tile dragged and let go on the tree writes nothing (ruling a)
#   4  a tile dragged and let go on the page pins one sticker there
#   5  the pinned sticker dragged elsewhere on the page is moved (a new row)
#   6  the sticker dragged and let go on the tree is left where it was
#   7  its x removes it
#   8  Place pins the chosen sticker mid-page (ruling d)
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export RD_WINDOW=1280x800
export BURL_UI_SCRIPT='stamp-stickers,shader-feature-on,expand-all,down,down,down'

# The geometry the scenarios measured at 1280x800: the "+ stamp" button in
# the path row; the panel at 782,492 with the fire tile (slot 1) at
# 870..944 x 520..580 and Place at 790..860 x 744..768.
BUTTON_X=1003; BUTTON_Y=10
TILE_X=907; TILE_Y=550
PANEL_SPOT_X=1000; PANEL_SPOT_Y=700
TREE_X=200; TREE_Y=300
DROP_X=600; DROP_Y=300
MOVE_X=800; MOVE_Y=400
PLACE_X=825; PLACE_Y=756
PANEL_CROP=250x284+782+492
# The button, drawn only with the pointer over the path row (61x17 at
# 973,2), and the text area below the row, with the stickers' panel
# corner left out.
BUTTON_CROP=61x17+973+2
BELOW_ROW_CROP=640x440+400+30
# The panel's Cancel button: still while the panel is open (the tiles are
# live shaders, so the panel as a whole never holds still).
CANCEL_CROP=70x24+868+744

X() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" "$@"; }

stamps()   { rd_sql "SELECT count(*) FROM stamps"; }
removals() { rd_sql "SELECT count(*) FROM stamp_removals"; }
# The live spot of the newest row, as x,y.
spot() { rd_sql "SELECT x || ',' || y FROM stamps ORDER BY at DESC, stable_id DESC LIMIT 1"; }

region_diff() { # a, b, crop
  convert "$RD_WORK/$1.png" -crop "$3" +repage "$RD_WORK/$1.crop.png"
  convert "$RD_WORK/$2.png" -crop "$3" +repage "$RD_WORK/$2.crop.png"
  compare -metric AE "$RD_WORK/$1.crop.png" "$RD_WORK/$2.crop.png" null: 2>&1 | head -1 | awk '{print $1}'
}

check_gt() { # description, actual, floor
  local verdict=PASS
  [ "$2" -gt "$3" ] 2>/dev/null || { verdict=FAIL; RD_RC=1; }
  printf '  %-4s %-60s %s (want > %s)\n' "$verdict" "$1" "$2" "$3"
}

# A held press at (x, y), a sweep to (x2, y2) in small steps so every frame
# sees the pointer move, and a release.
drag() { # x, y, x2, y2
  X mousemove --sync --window "$RD_WIN" "$1" "$2"; sleep 0.1
  X mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"
  local i
  for i in $(seq 1 20); do
    X mousemove --window "$RD_WIN" $(( $1 + ($3 - $1) * i / 20 )) $(( $2 + ($4 - $2) * i / 20 ))
    sleep 0.03
  done
  sleep 0.2
  X mouseup --window "$RD_WIN" 1; sleep 0.6
}

rd_start

# --- 0. controls --------------------------------------------------------
geom="$(X getwindowgeometry "$RD_WIN" 2>/dev/null | awk '/Geometry/ {print $2}')"
rd_check_eq "window geometry, asserted before any input" "1280x800" "$geom"
[ "$geom" = "1280x800" ] || rd_die "window is $geom, not 1280x800: every coordinate below would land somewhere else"
got="$(rd_sql_until "SELECT count(*) FROM shaders WHERE name IN ('party', 'fire', 'bin-on-fire', 'wait')" "4" 15)"
rd_check_eq "the four stickers are in the file, as the seed says" "4" "$got"
[ "$got" = "4" ] || rd_die "the seed did not land, so every gesture below would be read against nothing"
rd_shot base
sleep 3
rd_check_eq "CONTROL no input for 3 s: stamps written" "0" "$(stamps)"

# --- 1. the button shows on hover and opens the panel -------------------
# Merge review item 3 B: "+ stamp" shows only while the pointer is over the
# path row. The pointer on the page, then on the row: the button's
# rectangle changes, and only there.
X mousemove --sync --window "$RD_WIN" "$DROP_X" "$DROP_Y"; sleep 0.6
rd_shot nohover
X mousemove --sync --window "$RD_WIN" "$BUTTON_X" "$BUTTON_Y"; sleep 0.6
rd_shot hover
check_gt "1: the button appears with the pointer over the path row, pixels" "$(region_diff nohover hover "$BUTTON_CROP")" 200
rd_check_eq "1: ...and nothing else on the page moved, pixels outside the row" "0" "$(region_diff nohover hover "$BELOW_ROW_CROP")"
rd_click "$BUTTON_X" "$BUTTON_Y"
rd_shot panel
check_gt "1: the panel is drawn, pixels that moved in its rectangle" "$(region_diff base panel "$PANEL_CROP")" 5000

# --- 2. let go on the panel: nothing (ruling a) --------------------------
drag "$TILE_X" "$TILE_Y" "$PANEL_SPOT_X" "$PANEL_SPOT_Y"
rd_check_eq "2: a drag let go on the panel writes no stamp" "0" "$(stamps)"
rd_shot after2
rd_check_eq "2: the panel is still open: its Cancel button, pixels that differ" "0" "$(region_diff panel after2 "$CANCEL_CROP")"
check_gt "2: ...and that button is not the page under it, pixels against no panel" "$(region_diff base after2 "$CANCEL_CROP")" 200

# --- 3. let go on the tree: nothing (ruling a) ---------------------------
drag "$TILE_X" "$TILE_Y" "$TREE_X" "$TREE_Y"
rd_check_eq "3: a drag let go on the tree writes no stamp" "0" "$(stamps)"

# --- 4. let go on the page: pinned --------------------------------------
drag "$TILE_X" "$TILE_Y" "$DROP_X" "$DROP_Y"
got="$(rd_sql_until "SELECT count(*) FROM stamps" "1" 10)"
rd_check_eq "4: a drag let go on the page writes one stamp" "1" "$got"
rd_check_eq "4: it is fire" "fire" "$(rd_sql "SELECT shader FROM stamps")"
first="$(spot)"
rd_note "4: pinned at $first (eighths of a cell)"
rd_shot after4
check_gt "4: the panel closed, pixels that moved in its rectangle" "$(region_diff panel after4 "$PANEL_CROP")" 5000

# --- 5. move it ----------------------------------------------------------
drag "$DROP_X" "$DROP_Y" "$MOVE_X" "$MOVE_Y"
got="$(rd_sql_until "SELECT count(*) FROM stamps" "2" 10)"
rd_check_eq "5: a move writes a second row for the sticker" "2" "$got"
rd_check_eq "5: one lineage" "1" "$(rd_sql "SELECT count(DISTINCT lineage) FROM stamps")"
moved="$(spot)"
[ "$moved" != "$first" ] && rd_check_eq "5: the newest row's spot differs from the first" "differs" "differs" \
                         || rd_check_eq "5: the newest row's spot differs from the first" "differs" "$moved"

# --- 6. let a move go on the tree: left where it was ---------------------
drag "$MOVE_X" "$MOVE_Y" "$TREE_X" "$TREE_Y"
sleep 1
rd_check_eq "6: a move let go on the tree writes no row" "2" "$(stamps)"
rd_check_eq "6: the sticker is where it was" "$moved" "$(spot)"

# --- 7. the x removes it -------------------------------------------------
# The x is at the sticker's top right corner: 44 px square, held by its
# middle, so after the move its top-left is (MOVE - 22).
rd_click "$((MOVE_X - 22 + 44))" "$((MOVE_Y - 22))"
got="$(rd_sql_until "SELECT count(*) FROM stamp_removals" "1" 10)"
rd_check_eq "7: the x writes one removal" "1" "$got"

# --- 8. Place pins mid-page (ruling d) -----------------------------------
rd_click "$BUTTON_X" "$BUTTON_Y"
rd_click "$PLACE_X" "$PLACE_Y"
got="$(rd_sql_until "SELECT count(DISTINCT lineage) FROM stamps" "2" 10)"
rd_check_eq "8: Place pins a second sticker" "2" "$got"

echo
[ "$RD_RC" -eq 0 ] && echo "stamp-drag-gesture: all cases passed" || echo "stamp-drag-gesture: FAILED"
exit "$RD_RC"

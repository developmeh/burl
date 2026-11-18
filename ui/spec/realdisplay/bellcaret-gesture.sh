#!/usr/bin/env bash
# realdisplay: case
# BUG BELLCARET (plan 285, note 1494; Paul, 2026-11-18: "when i click a
# question from the bell the caret should move to that quetion in thate
# note"), with a real pointer and real keys: the bell opens on Questions,
# a click on Getting started's row opens the note in the reading view with
# the reading caret on its question's heading (plan 369 Q6, ruling (B)),
# and Enter then Z -- Enter opens the editor AT the reading caret -- puts
# the Z at the start of that heading, which the notebook file shows.
#
# The render scenario bellcaret-below-fold reaches the row through a
# scripted `click:` (`App#handle_click`); `App#update_bell` reads raylib's
# own mouse while the popup is up, and that half is this file's.
#
# The world is bellcaret-below-fold's seed (Getting started's question
# below 60 filler lines; tracking off, so the bell opens on Questions with
# rows A nested note, then Getting started). Geometry is that scenario's
# at 1280x800: the bell at 1110,790 (bell-off-popup's click); the popup's
# box 188 high ending 4 px above the 774 px content, so y 582-770; its
# rows at y 636-680 and 680-724.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

render=$(cd ../render && pwd)
cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(cat "$render/seed/bellcaret-below-fold.sql")"
export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all"
export RD_WINDOW=1280x800

BELL_X=1110; BELL_Y=790
POPUP="440 188 616 582"   # w h x y, the popup's box
BODY="480 700 400 30"     # the body pane, as w h x y
ROW_GS_X=700; ROW_GS_Y=702
HEADING='## Keep the 16 px gutter? {single}'

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
gs_heading() { rd_sql "SELECT text FROM blocks WHERE stable_id = '01a1121701607000800000000001a903'"; }

rd_start
rd_assert_hold_margin
rd_control_idle
rd_check_eq "the seed fired: the heading is in the file" "$HEADING" "$(gs_heading)"
rd_shot c0

rd_click $BELL_X $BELL_Y; rd_shot c1
more_than "a click on the bell draws the popup (popup px)" 0 "$(px "$(rd_diff_in c0 c1 $POPUP)")"

rd_click $ROW_GS_X $ROW_GS_Y; rd_shot c2
more_than "a click on Getting started's row changes the body (body px)" 0 "$(px "$(rd_diff_in c1 c2 $BODY)")"

# The reading caret is on the heading at column 0 exactly when Enter
# (read-edit) then Z puts the Z there. Escape leaves the editor, which
# flushes the note.
rd_key Return
rd_key Z
rd_key Escape
rd_sql_until "SELECT text FROM blocks WHERE stable_id = '01a1121701607000800000000001a903'" "Z$HEADING" 10
rd_check_eq "Enter then Z after the click lands at the start of the question's heading" "Z$HEADING" "$(gs_heading)"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

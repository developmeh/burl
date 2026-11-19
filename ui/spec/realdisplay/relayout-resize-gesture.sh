#!/usr/bin/env bash
# realdisplay: case
# Plan 285 N1 (note 1523, part two): a real window resize keeps the caret's
# line at its height. 'Getting started' is 60 list items long enough to
# wrap to two rows each. The reading caret is put on line 20 with the view
# scrolled to line 30 first (Ctrl+G :30, then :20), so it stands mid-pane.
# Then the window manager's resize is played by xdotool: the window goes
# from 1280x800 to 1000x800, which narrows the body and re-wraps every line
# above the caret. Once in the reading view and once in the editor.
#
# Predicted before the first run, from note 1523's trace runs of the same
# world: line 20 painted at y 318 with body scroll 24. After the resize,
# line 20 is still the caret's line, still painted at y 318, and the scroll
# is 43. On a build without N1 (52c156f8) the line is painted at y 736 and
# the scroll stays 24.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

LINE20=00000000000000000000000000dd0020
TEXT="The quick brown fox jumps over the lazy dog while the long sentence keeps going so that it wraps across rows at any width."
seed() {
  echo "DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  echo "DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  local n
  for n in $(seq 1 60); do
    printf "INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b%03d', '- Line %d. %s', '00000000000000000000000000dd%04d')\n" "$n" "$n" "$TEXT" "$n"
  done
  echo "UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'"
}

traced() { tail -1 "$trace" | sed -n "s/.*\"$1\":\"\{0,1\}\([^\",}]*\).*/\1/p"; }

# One case: VIEW is "read" or "src"; the script places the caret, and the
# editor case opens the editor on it.
resize_case() {
  local view=$1 script=$2 id_key=$3 y_key=$4
  cfg=$(mktemp -d)
  trace=$cfg/trace.jsonl
  export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
  export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
  BURL_UI_SEED_SQL="$(seed)"; export BURL_UI_SEED_SQL
  export BURL_UI_SCRIPT="$script"
  export BURL_UI_CARET_TRACE=$trace
  export RD_WINDOW=1280x800
  echo "== $view"
  rd_start
  rd_assert_hold_margin
  rd_control_idle
  rd_check_eq "$view: the caret is on line 20 (the fixture fired)" "$LINE20" "$(traced "$id_key")"
  rd_check_eq "$view: line 20 is mid-pane, at y 318, scroll 24" "318 24" "$(traced "$y_key") $(traced scroll)"
  geometry=$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" getwindowgeometry "$RD_WIN" | sed -n 's/.*Geometry: //p')
  rd_check_eq "$view: the window is 1280x800 before the resize" "1280x800" "$geometry"

  DISPLAY="$RD_DISP" "$RD_XDOTOOL" windowsize --sync "$RD_WIN" 1000 800
  sleep 1
  geometry=$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" getwindowgeometry "$RD_WIN" | sed -n 's/.*Geometry: //p')
  rd_check_eq "$view: the window is 1000x800 after the resize (the gesture landed)" "1000x800" "$geometry"
  rd_check_eq "$view: the caret is still on line 20" "$LINE20" "$(traced "$id_key")"
  rd_check_eq "$view: line 20 is still painted at y 318" 318 "$(traced "$y_key")"
  rd_check_eq "$view: the view scrolled to hold it (24 to 43)" 43 "$(traced scroll)"

  # The input control: Escape gives the tree the keys, and a Down must
  # visibly move the selection (`rd_control_input` refuses the run if not).
  rd_key Escape
  rd_control_input
  alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
  rd_check_eq "$view: the app is alive after the resize" yes "$alive"
  echo "$view: idle control was $RD_IDLE_DELTA px."
  rd_cleanup
  trap - EXIT
  rm -rf "$cfg"
}

PLACE="expand-all,down,find,type::30,find-open,find,type::20,find-open"
resize_case read "$PLACE" read_line_id read_y
resize_case src "$PLACE,edit-body" src_line_id src_y
exit "$RD_RC"

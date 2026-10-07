#!/usr/bin/env bash
# realdisplay: case
# Plan 185 slice 3: the CONTEXT ANNOTATIONS section under a real pointer.
#
# The render scenarios drive `click:` straight into `#handle_click`, so
# they never ask `PressRoute` anything -- and the routing is the part of
# this slice that only a real press can reach. A press in the CONTEXT
# column while the body is being edited is a `LeaveAndClick` unless the
# section's controls are in `in_context_controls`; leaving first would
# close the very cards [expand all] opens. So:
#
#   1. [x] on the orphan, in nav mode: the row goes (CONTEXT pixels
#      move) and the `annotations` table is byte-identical -- dismissing
#      writes nothing (Paul, 2026-10-06).
#   2. [expand all] while editing: the cards open (the body moves by a
#      card's worth) and the footer's mode chip still says `src`.
#   3. A line's row while editing: still `src`.
#   4. [collapse all]: the body is back to what it was before 2.
#
# Usage: BURL_UI=$(nix build --no-link --print-out-paths .#burl-ui)/bin/burl-ui \
#          ui/spec/realdisplay/annotations-gesture.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
# The render scenarios' world (annotations-section): four lines, remarks
# on lines 0 (three) and 2, and line 3's remark retired by a second
# writer's delete. Ends in nav mode, where the input control below runs.
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:mine at the desk a line that somebody remarked on while it was being edited\na plain line under it\nthird line remarked\na fourth line that goes,paste,annotate:0:is this still true after the 542 rebuild,annotate:0:yes re-measured and the rules line still holds,annotate:0:then note it in HANDOFF,annotate:2:check this against the golden,annotate:3:this line is about to go,remote-delete:3,escape"
export RD_WINDOW=1280x800

# Geometry, from the annotations-* manifests at 1280x800: the section's
# header row at y 250, its rows 22 apart, the button at x 1217.
TOGGLE="1245 261"
ROW0="1100 283"
ORPHAN_X="1268 327"
# The body pane, and the footer's nav/src chips as the real display draws
# them (x 1137-1200 beside a "saved 14:32"), not the save text
# beside them, which counts down on its own).
BODY="678 760 381 0"
CHIP="80 20 1130 780"
CONTEXT="219 500 1061 240"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
annotations_dump() { rd_sql "SELECT stable_id, line_stable_id, at, line_text, text, coalesce(retired_at, '-') FROM annotations ORDER BY stable_id" | sha256sum | cut -c1-16; }
more_than() { # description, threshold, n
  if [ "$3" -gt "$2" ]; then printf '  PASS %-60s %s px (want more than %s)\n' "$1" "$3" "$2"
  else printf '  FAIL %-60s %s px (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi
}
at_most() { # description, threshold, n
  if [ "$3" -le "$2" ]; then printf '  PASS %-60s %s px (want at most %s)\n' "$1" "$3" "$2"
  else printf '  FAIL %-60s %s px (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

# 1. Dismiss, in nav mode.
before=$(annotations_dump)
rows_before=$(rd_sql "SELECT count(*) FROM annotations WHERE retired_at IS NOT NULL")
rd_shot d0
rd_click $ORPHAN_X; rd_shot d1
more_than "[x] removes the orphan's row from CONTEXT" 200 "$(px "$(rd_diff_in d0 d1 $CONTEXT)")"
rd_check_eq "...and the annotations table is byte-identical" "$before" "$(annotations_dump)"
rd_check_eq "...and the remark is still retired, not deleted" "$rows_before" "$(rd_sql "SELECT count(*) FROM annotations WHERE retired_at IS NOT NULL")"
rd_check_eq "...and there is one retired remark to keep" 1 "$rows_before"

# Into the editor with Ctrl+E. (A press on the body in nav mode places
# a reading caret, #476, and does not enter the editor.)
rd_chord ctrl e; rd_shot e0
# The chip says src now: e0's chips differ from d1's (nav) -- the
# positive control for the chip comparisons below.
more_than "Ctrl+E enters the editor (chip moves)" 20 "$(px "$(rd_diff_in d1 e0 $CHIP)")"

# 2. [expand all] while editing.
rd_click $TOGGLE; rd_shot e1
more_than "[expand all] opens the cards (body moves)" 5000 "$(px "$(rd_diff_in e0 e1 $BODY)")"
at_most "...and the press stayed in the editor (chip unchanged)" 0 "$(px "$(rd_diff_in e0 e1 $CHIP)")"

# 3. A line's row while editing.
rd_click $ROW0; rd_shot e2
at_most "a row's press stays in the editor (chip unchanged)" 0 "$(px "$(rd_diff_in e1 e2 $CHIP)")"
more_than "...and the cards are still open (body unlike before expand)" 5000 "$(px "$(rd_diff_in e0 e2 $BODY)")"

# 4. [collapse all].
rd_click $TOGGLE; rd_shot e3
at_most "[collapse all] closes them: body as before [expand all]" 200 "$(px "$(rd_diff_in e0 e3 $BODY)")"
at_most "...still in the editor" 0 "$(px "$(rd_diff_in e0 e3 $CHIP)")"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

if [ -n "${RD_KEEP:-}" ]; then
  mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/
fi
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# Plan 412 slice F1, Fork a note, driven by a real pointer. Run it with
# `just realdisplay`.
#
# `BURL_UI_SCRIPT` reaches the "fork" action by name, and
# `fork_dialog_spec.cr` proves what the dialog does from there. Neither
# can prove the three real doors: the right-click that opens the menu,
# the "Fork..." row, and a raygui checkbox, which reads raylib's pointer
# and nothing else. This case drives all three and reads the written
# file and home's record with sqlite3.
#
# ## What it asserts
#
# 1. Before any gesture: no fork file, and home records no fork
#    (absence control for both later readings).
# 2. Right-click A nested note's row, click "Fork...": the dialog is up,
#    and still nothing is written.
# 3. Click the "notes it links to" box, then Fork: the file holds only
#    A nested note. Had the box click not landed, the file would also
#    hold Getting started and the Linked from home folder, which is what
#    makes the box's effect readable off the file.
# 4. Home records exactly one fork, and the app is alive.
#
# Coordinates at 800x450, read off this rig's own captures (lane-412f1,
# 2026-10-30): the selected row is at y 75; the menu opened at (60, 75)
# draws "Fork..." at y 185-207, under "Copy reference >"; the dialog is
# 560 wide at x 120, its "notes it links to" box at x 128-144, y 131-147,
# and its Fork button at x 128-396, y 364-392.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
# Setup by script, gestures by hand: the selection on A nested note.
export BURL_UI_SCRIPT=expand-all,down,down,down

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

fork="$RD_WORK/a-nested-note.burl"
fork_titles() { sqlite3 "file:$fork?mode=ro" "SELECT title FROM notes ORDER BY title" | paste -sd, -; }

# 1. Nothing yet.
present=no; [ -e "$fork" ] && present=yes
rd_check_eq "no fork file before any gesture" no "$present"
rd_check_eq "home records no fork before any gesture" 0 "$(rd_sql "SELECT count(*) FROM published_copies WHERE is_copy = 0")"

# 2. The menu row opens the dialog, and opening writes nothing.
rd_click 60 75 3
rd_shot s2-menu
rd_click 120 196
rd_shot s2-dialog
diff_open=$(rd_diff s2-menu s2-dialog)
diff_open=$(printf "%.0f" "${diff_open%% *}")
rd_check "the dialog drew over the menu" yes "$diff_open"
present=no; [ -e "$fork" ] && present=yes
rd_check_eq "opening the dialog writes no file" no "$present"

# 3. A real click on a raygui box, then Fork.
rd_click 136 139
rd_shot s3-unticked
rd_click 260 377
for _ in $(seq 1 20); do [ -e "$fork" ] && break; sleep 0.25; done
present=no; [ -e "$fork" ] && present=yes
rd_check_eq "Fork wrote the file" yes "$present"
if [ "$present" = yes ]; then
  rd_check_eq "the fork holds only the note, the links box unticked by a real click" \
    "A nested note" "$(fork_titles)"
fi

# 4. Home's record, and the app.
rd_sql_until "SELECT count(*) FROM published_copies WHERE is_copy = 0" 1 5
rd_check_eq "home records the fork" 1 "$(rd_sql "SELECT count(*) FROM published_copies WHERE is_copy = 0")"
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

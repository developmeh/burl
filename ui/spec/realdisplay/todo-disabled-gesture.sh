#!/usr/bin/env bash
# realdisplay: case
# The TODO section's PRIORITY dropdown on a line-less section, driven
# by a real pointer (plan 285 backlog, "Raygui.disable does not grey a
# raygui control"). Run it with `just realdisplay`.
#
# raygui reads the mouse itself, from inside `GuiDropdownBox`, so a
# render scenario's `click:` step (which goes through `#handle_click`)
# cannot reach it. Only a real pointer can.
#
# ## What it asserts, and the numbers it was built from
#
# At 800x450, on Second root note, the dropdown is {638, 296, 156, 18}
# and its open list's rows are 20px apart below it, so (716, 304) is the
# box, (716, 346) is the second item ((A)) and (716, 366) the third
# ((B)). Measured by lane-disabledlook (burl-44) on a build before the
# fix and one after, with the AE pixel counts these thresholds come from:
#
#     line-less click on the box     before 2864   after 56
#     live click on the box          before 14952  after 14952
#
# Before the fix the line-less click lit the box in raygui's focus blue,
# because the binding's `Raygui.disable` called `GuiEnable`. It never
# opened a list and never wrote: `#draw_todo_priority_dropdown` returns
# before using raygui's answer when there is no line. So the line-less
# arm asserts both halves -- no highlight (< 1000 px) and an unchanged
# line in the database -- and the live arm is the positive control: the
# same two clicks on a task open the list (> 5000 px) and write (B).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

OPEN_AT_LEAST=5000
INERT_AT_MOST=1000
BODY="select quote(body) from notes where title = 'Second root note';"

check_px() { # description, more|less, threshold, count
  local verdict n=${4%% *}
  if [ "$2" = more ]; then
    [ "$n" -gt "$3" ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  else
    [ "$n" -lt "$3" ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  fi
  printf '  %-4s %-56s %s px (want %s than %s)\n' "$verdict" "$1" "$n" "$2" "$3"
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

# Second root note, into the body, and a blank line above the first
# task: Return at the body's start, then Up onto the line it made.
rd_key Down; rd_chord ctrl e; rd_key Return; rd_key Up; sleep 0.5
rd_shot l0
rd_click 716 304; sleep 0.5; rd_shot l1
check_px "a line-less click leaves the dropdown inert" less "$INERT_AT_MOST" "$(rd_diff l0 l1)"
rd_click 716 346; sleep 0.5
rd_key Escape
# The line under the caret stays blank. Reading the whole body rather
# than the first line, so the read cannot pass on a save that has not
# landed: before it lands the body has no leading newline.
lineless="$(rd_sql_until "$BODY" "'
(A) 2026-08-23 Call Mom @phone +family
x 2026-08-01 Buy milk @errands
Write the +burl design addendum @desk, see [[Getting started]]
(B) Review the render goldens +burl'" 15)"
rd_check_eq "nothing was written onto the blank line" "'
(A) 2026-08-23 Call Mom @phone +family" "$(printf '%s' "$lineless" | head -2)"

# Positive control: the same two gestures with the caret on a task.
rd_chord ctrl e; rd_key Down; sleep 0.5
rd_shot v0
rd_click 716 304; sleep 0.5; rd_shot v1
check_px "a live click opens the list (control)" more "$OPEN_AT_LEAST" "$(rd_diff v0 v1)"
rd_click 716 366; sleep 0.5
rd_key Escape
live="$(rd_sql_until "$BODY" "'
(B) 2026-08-23 Call Mom @phone +family
x 2026-08-01 Buy milk @errands
Write the +burl design addendum @desk, see [[Getting started]]
(B) Review the render goldens +burl'" 15)"
rd_check_eq "a live pick writes (B) (control)" "'
(B) 2026-08-23 Call Mom @phone +family" "$(printf '%s' "$live" | head -2)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

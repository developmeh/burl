#!/usr/bin/env bash
# realdisplay: case
# The footer bell (plan 369 slice 2), with a real pointer and real keys:
# a click on the bell opens its popup, Esc closes it, a click on a row
# opens that note, and a click away closes it without selecting what was
# under the pointer.
#
# The render scenarios reach the same router through a scripted `click:`
# (`App#handle_click`), but never `App#update_bell`, which reads raylib's
# own mouse and keyboard while the popup is up. That half is this file's.
#
# The setup is bell-count's: an agent changes Welcome and asks a question
# in Getting started, so the bell reads 2 | 1 and Getting started is open.
# The script ends with `save`, so the footer reads "saved 14:32" from the
# first frame: left to the autosave, the save line shrinks a few seconds
# in and the chips, the bell and the popup move right under the pointer.
# Geometry is read off a render of this exact script at 1280x800: the bell
# is [1012, 782, 58, 16]; the popup stops left of CONTEXT, so its box is
# [616, 588, 440, 188], its
# rows at y 642 (Getting started) and 686 (Welcome).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,enable-changes,remote-insert:-1:An agent added this line.,down,remote-insert:0:,remote-insert:1:## Ship after the check is green? {single},remote-insert:2:,remote-insert:3:- [ ] Yes,remote-insert:4:- [ ] No,save"
export RD_WINDOW=1280x800

BELL_X=1040; BELL_Y=790
POPUP="440 188 616 588"   # w h x y: the popup's box
TREE="380 760 0 0"
ROW_WELCOME_Y=700
AWAY_X=200; AWAY_Y=120    # a tree row, Second root note, which a click away must not select

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
rd_shot b0
echo

# Open, then Esc. The presence first, so the absence after it is of a
# popup that was drawn.
rd_click $BELL_X $BELL_Y; rd_shot b1
more_than "a click on the bell draws the popup (popup px)" 0 "$(px "$(rd_diff_in b0 b1 $POPUP)")"
rd_key Escape; rd_shot b2
at_most "Esc takes it away again (popup px vs before)" 0 "$(px "$(rd_diff_in b0 b2 $POPUP)")"

# A click away: the popup closes and the tree row under the pointer is not
# selected. The tree is compared with the frame before the popup opened.
rd_click $BELL_X $BELL_Y; rd_shot b3
more_than "the bell opens it again (popup px)" 0 "$(px "$(rd_diff_in b2 b3 $POPUP)")"
rd_click $AWAY_X $AWAY_Y; rd_shot b4
at_most "a click away closes it (popup px vs before)" 0 "$(px "$(rd_diff_in b2 b4 $POPUP)")"
at_most "and selects nothing under the pointer (tree px vs before)" 0 "$(px "$(rd_diff_in b2 b4 $TREE)")"

# A row: Welcome opens. The tree's selection moves, which is the liveness
# for the absences above: the same tree ruler does see a selection change.
rd_click $BELL_X $BELL_Y; rd_shot b5
more_than "the bell opens it a third time (popup px)" 0 "$(px "$(rd_diff_in b4 b5 $POPUP)")"
rd_click 700 $ROW_WELCOME_Y; rd_shot b6
more_than "a click on Welcome's row selects Welcome (tree px)" 0 "$(px "$(rd_diff_in b5 b6 $TREE)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

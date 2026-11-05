#!/usr/bin/env bash
# realdisplay: case
# The footer bell clicked while a note is being edited (plan 369 slice 2,
# burl-support's F1). Leaving the editor re-lays the footer out -- the
# save line changes width and the changes chip comes back -- so the bell
# moves under the pointer. The press was answered at the layout after
# the leave, which was never drawn:
#
#   (b) nothing typed: the bell sits past CONTEXT's x, the click-away
#       replayed the click there after the leave, and the bell had moved
#       59 px left -- the first click did nothing visible.
#   (a) after typing: the wider save line puts the bell between the panes,
#       where the click-away routes nowhere, and the click was swallowed.
#
# A scripted `click:` reaches `App#handle_click` and never this route
# (`PressRoute.body_gesture`), so only a real pointer sees it.
#
# The setup is bell-count's world, saved, then `edit-body`. Geometry is
# read off renders of this exact setup at 1280x800: editing with nothing
# typed, the bell is [1071, 782, 58, 16]; after one typed key, [1000, 782,
# 58, 16]. The popup, after the leave, opens at x 559 or 616 depending on
# where the bell went; POPUP covers both.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,enable-changes,remote-insert:-1:An agent added this line.,down,remote-insert:0:,remote-insert:1:## Ship after the check is green? {single},remote-insert:2:,remote-insert:3:- [ ] Yes,remote-insert:4:- [ ] No,save,edit-body"
export RD_WINDOW=1280x800

BELL_B_X=1100   # the bell while editing, nothing typed
BELL_A_X=1030   # the bell while editing, after one typed key
BELL_Y=790
POPUP="497 188 559 588"   # w h x y: both places the popup can open
FOOTER_AWAY="500 790"     # the footer between the panes, with no target

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
rd_shot e0
echo

# (b): editing, nothing typed. One click.
rd_click $BELL_B_X $BELL_Y; rd_shot e1
more_than "(b) one click on the bell while editing opens the popup (px)" 0 "$(px "$(rd_diff_in e0 e1 $POPUP)")"
rd_key Escape; rd_shot e2
at_most "Esc closes it (popup px vs before)" 0 "$(px "$(rd_diff_in e0 e2 $POPUP)")"

# The control: back into the editor (Ctrl+E), a key typed, then a click on the
# footer away from the bell. That leaves the editor too, and paints
# nothing where the popup goes, so a presence below is the popup.
rd_chord ctrl e; rd_key x; rd_shot e3
rd_click $FOOTER_AWAY; rd_shot e4
at_most "control: leaving the editor alone paints no popup (px)" 0 "$(px "$(rd_diff_in e3 e4 $POPUP)")"

# (a): editing again, a key typed, so the bell sits between the panes.
rd_chord ctrl e; rd_key x; rd_shot e5
rd_click $BELL_A_X $BELL_Y; rd_shot e6
more_than "(a) one click on the bell after typing opens the popup (px)" 0 "$(px "$(rd_diff_in e5 e6 $POPUP)")"

rd_key Escape
rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

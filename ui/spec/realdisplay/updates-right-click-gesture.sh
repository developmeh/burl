#!/usr/bin/env bash
# realdisplay: case
# A real right-click on a row of the Updates view opens the row's menu (plan
# 369 slice 5, "Convert to task"; plan 285, REVIEW 1698).
#
# `PressRoute.tree_press` handed a right press in the body pane to the tree
# machine, which hit-tests the tree pane alone, so only a scripted
# `right-click:` (`App#handle_right_click`) could open the menu. The render
# scenarios convert-menu and its neighbours were green throughout. The fix is
# the `RightUpdates` arm.
#
# Setup is updates-gesture's: the bell's first number, then 'Open Updates'. The
# view's first row (Getting started) is [410,112,614,44]; the menu opens at the
# pointer, so the band under (600,134) is bare before and drawn after.
# The absence control is a right press on the view where there is no row (the
# view closes whatever was open and opens nothing), and the idle control is
# rd_control_idle's.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,enable-changes,remote-insert:-1:An agent added this line.,down,remote-insert:0:,remote-insert:1:## Ship after the check is green? {single},remote-insert:2:,remote-insert:3:- [ ] Yes,remote-insert:4:- [ ] No,save"
export RD_WINDOW=1280x800

FIRST_X=1037; BELL_Y=790; OPEN_UPDATES="660 758"
MENU_BAND="170 44 600 134"    # w h x y: where the row menu opens for a press at (600,134)

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle

rd_shot u0
rd_click $FIRST_X $BELL_Y
rd_click $OPEN_UPDATES
# The view's questions tab: the Ship question is its one row (the view opens
# on "new remarks", which has none here).
rd_click 745 41; rd_shot v1
# The view must be up, or every absence below passes on nothing.
more_than "the view is up (header band vs the tree)" 0 "$(px "$(rd_diff_in u0 v1 640 60 400 0)")"

# The press: right button (3) on the first row.
rd_click 600 134 3; rd_shot r1
more_than "a real right-click on a row draws the row's menu (menu band)" 0 "$(px "$(rd_diff_in v1 r1 $MENU_BAND)")"

# Away from every row, the view closes the menu and opens nothing.
rd_click 700 600 3; rd_shot r2
at_most "a right-click on no row closes it (menu band back to the view)" 0 "$(px "$(rd_diff_in v1 r2 $MENU_BAND)")"

[ -n "${RD_KEEP:-}" ] && cp "$RD_WORK"/*.png "$RD_KEEP"/
rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

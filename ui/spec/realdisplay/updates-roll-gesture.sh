#!/usr/bin/env bash
# realdisplay: case
# The Updates view's 'day' rolls with real time while it sits open and idle
# (burl-support's F3 on b155df4f; burl-coordinator, 2026-11-06: a refresh
# once a minute while 'day' or 'week' is shown). The render scenarios reach
# the ticker through a script's `wait:`, never through a real frame's
# `#update_tree`; this is the frame's half.
#
# Every note is made 23 h 59 min old at launch, so the six are under 'day'
# for about a minute. The view opens on 'day', and with no input for 75 s
# the rows go. The control is 'all', which the ticker leaves alone: its
# rows stay, however long it sits.
#
# Geometry off renders of this script at 1280x800: the bell, at 0 | 0 and
# with no 'changes' chip beside it, is [1071,782,58,16]; the empty popup's
# 'Open Updates' is [626,750,86,18];
# the view's 'day' tab is [541,32,36,20] and 'all' [631,32,26,20]; its rows
# start at y 112.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,remote-age:1439m,enable-changes,save"
export RD_WINDOW=1280x800

ROWS="614 300 410 112"   # w h x y: the view's rows

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
rd_shot r0
echo

# The view on 'day': six rows now.
rd_click 1090 790
rd_click 660 758
rd_click 559 42; rd_shot r1
more_than "'day' lists the notes (rows px vs before the view)" 0 "$(px "$(rd_diff_in r0 r1 $ROWS)")"

# 75 s with no input: past 24 h, and past a minute's tick.
sleep 75; rd_shot r2
more_than "with no input, 'day' rolls and its rows go (rows px)" 0 "$(px "$(rd_diff_in r1 r2 $ROWS)")"

# The control: 'all' keeps its rows through the same wait.
rd_click 644 42; rd_shot a1
more_than "'all' lists the notes (rows px vs the rolled 'day')" 0 "$(px "$(rd_diff_in r2 a1 $ROWS)")"
sleep 75; rd_shot a2
at_most "and with no input, 'all' does not change (rows px)" 0 "$(px "$(rd_diff_in a1 a2 $ROWS)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the waits" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

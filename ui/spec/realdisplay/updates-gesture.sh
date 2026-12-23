#!/usr/bin/env bash
# realdisplay: case
# The bell's tabs and the Updates view (plan 369 slice 3 and BELLTABS),
# with a real pointer and real keys:
#
# - a press on the bell's SECOND number opens the popup on Questions, from
#   the tree and from the editor (BELLTABS; a footer press goes through
#   PressRoute, #457's class, and the editor's through LeaveAndPressFooter,
#   the bell's F1), with a press on the FIRST number as the control;
# - 'Open Updates' opens the view; a real click on a row opens the note
#   with '← Updates'; Esc goes back to the list, and Esc again closes it.
#
# The render scenarios reach the same code through a scripted `click:`
# (`App#handle_click`), never through PressRoute or raylib's own keys.
#
# The setup is bell-gesture's (2 | 1, Getting started open, `save` so the
# footer reads "saved 14:32" from the first frame). Geometry is read off
# renders of this exact script at 1280x800: the bell is [1012,782,58,16],
# its first number near x 1037 and its second near 1062; editing, the bell
# is [1071,782,58,16] and its second number near 1121. The popup's right
# edge stops left of CONTEXT, at 1056: on Changes (two rows) its box is
# [616,588,440,188]; on Questions (one row) [616,632,440,144], so the band
# y 588-628 is popup on Changes and bare on Questions. 'Open Updates' is
# [626,750,86,18]; the view's first row (Getting started) is
# [410,112,614,44], and '← Updates' is [918,10,80,22].
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,enable-changes,remote-insert:-1:An agent added this line.,down,remote-insert:0:,remote-insert:1:## Ship after the check is green? {single},remote-insert:2:,remote-insert:3:- [ ] Yes,remote-insert:4:- [ ] No,save"
export RD_WINDOW=1280x800

FIRST_X=1037; SECOND_X=1062; EDIT_SECOND_X=1121; BELL_Y=790
TOP_BAND="440 40 616 588"     # w h x y: popup on Changes, bare on Questions
LOW_BAND="440 100 616 640"    # popup on either tab
OPEN_UPDATES="660 758"
HEADER="640 60 400 0"         # the view's title and tabs
ROWS="614 94 410 112"         # the view's two rows
BACK="80 22 918 10"           # '← Updates'

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
rd_shot u0
echo

# The control first: the first number opens Changes, two rows tall, so the
# top band is drawn. This is what shows the band can see a popup.
rd_click $FIRST_X $BELL_Y; rd_shot c1
more_than "the first number opens a popup reaching the top band (Changes)" 0 "$(px "$(rd_diff_in u0 c1 $TOP_BAND)")"
rd_key Escape; rd_shot c2
at_most "Esc closes it (low band vs before)" 0 "$(px "$(rd_diff_in u0 c2 $LOW_BAND)")"

# The second number: a popup, one row tall, so the top band stays bare.
rd_click $SECOND_X $BELL_Y; rd_shot q1
more_than "the second number opens a popup (low band)" 0 "$(px "$(rd_diff_in u0 q1 $LOW_BAND)")"
at_most "a one-row popup: Questions, not Changes (top band vs before)" 0 "$(px "$(rd_diff_in u0 q1 $TOP_BAND)")"
rd_key Escape; rd_shot q2
at_most "Esc closes it (low band vs before)" 0 "$(px "$(rd_diff_in u0 q2 $LOW_BAND)")"

# The same press from the editor, where the leave moves the bell before
# the popup opens (LeaveAndPressFooter).
rd_chord ctrl e; rd_shot e0
rd_click $EDIT_SECOND_X $BELL_Y; rd_shot e1
more_than "from the editor, the second number opens a popup (low band)" 0 "$(px "$(rd_diff_in u0 e1 $LOW_BAND)")"
at_most "and it is Questions (top band vs before)" 0 "$(px "$(rd_diff_in u0 e1 $TOP_BAND)")"
rd_key Escape; rd_shot e2

# The view: the first number's popup, then 'Open Updates'.
rd_click $FIRST_X $BELL_Y; rd_shot v0
more_than "the first number opens Changes again (top band)" 0 "$(px "$(rd_diff_in u0 v0 $TOP_BAND)")"
rd_click $OPEN_UPDATES; rd_shot v1
more_than "'Open Updates' draws the view (header px)" 0 "$(px "$(rd_diff_in u0 v1 $HEADER)")"
at_most "with no '← Updates' over it (back px vs before)" 0 "$(px "$(rd_diff_in u0 v1 $BACK)")"

# A real click on the first row: the note, with '← Updates'.
rd_click 600 134; rd_shot v2
more_than "a row click opens the note: the view's header is gone" 0 "$(px "$(rd_diff_in v1 v2 $HEADER)")"
more_than "and '← Updates' is drawn (back px vs the view)" 0 "$(px "$(rd_diff_in v1 v2 $BACK)")"

# Stay past the look's dwell, then Esc: back to the list as it was left,
# with the note looked at and gone from it.
sleep 2.5
rd_key Escape; rd_shot v3
at_most "Esc goes back to the list (header px vs the view)" 0 "$(px "$(rd_diff_in v1 v3 $HEADER)")"
at_most "and '← Updates' is gone (back px vs the view)" 0 "$(px "$(rd_diff_in v1 v3 $BACK)")"
more_than "the row looked at has left the list (rows px vs the view)" 0 "$(px "$(rd_diff_in v1 v3 $ROWS)")"

# The link itself, with a real click: open the row now first (Welcome),
# then '← Updates'.
rd_click 600 134; rd_shot v4
more_than "the next row opens its note ('← Updates' drawn)" 0 "$(px "$(rd_diff_in v3 v4 $BACK)")"
rd_click 958 21; rd_shot v5
at_most "a click on '← Updates' goes back to the list (header px vs the view)" 0 "$(px "$(rd_diff_in v1 v5 $HEADER)")"
at_most "and the link is gone (back px vs the view)" 0 "$(px "$(rd_diff_in v1 v5 $BACK)")"

# Esc again: the view closes.
rd_key Escape; rd_shot v6
more_than "Esc again closes the view (header px vs the view)" 0 "$(px "$(rd_diff_in v1 v6 $HEADER)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

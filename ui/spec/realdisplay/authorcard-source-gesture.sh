#!/usr/bin/env bash
# realdisplay: case
# The source view's author card (plan 411 backlog; REVIEW 1097's legend
# for j4-changes-view-authors: "hovering a tinted line there shows the
# same card"), driven by a real pointer: resting on a changed line's
# tinted gutter for a second shows who wrote it; resting on the same
# line's text, or off every tint, shows nothing.
#
# The setup is `seen-source-author`'s: Welcome a release checklist,
# saved; the switch on; a second write by line identity (scripted, since
# the write is not the gesture under test); the source view; the lines
# attributed to an import from "Mac copy", so the card is the grey merged
# card.
#
# ## The ruler
#
# The card is measured in its own rectangle, (405, 124) 300x60, where the
# render scenario draws it with the pointer at (405, 107) on the
# changelog line's gutter. Every reading compares that rectangle against
# the frame taken with the pointer parked on the page below the text, so
# "nothing shown" is 0 px and a card is thousands.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo
OLD='# Release checklist\n- [ ] Tag v1.64.0\n- [ ] Write the changelog\n- [ ] Push to sr.ht\n\nShip after the check is green.'
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:$OLD,paste,escape,save,enable-changes,remote-remove:3,remote-set:2:- [ ] Write the changelog from the merge bodies,remote-insert:0:- [ ] Run just check,edit-body,attribute-all:import:Mac copy:lenovo:3f9a2c1b77e0d4a5"
export RD_WINDOW=1280x800

CARD="300 60 405 124" # w h x y

rd_move() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; }
rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
# The autosave the setup armed lands, so the footer stops counting down.
sleep 7

# The baseline: the pointer parked on the page under the text, off every
# tint, resting longer than the settle.
rd_move 600 400; sleep 1.6; rd_shot s0-parked

# Presence first, so input is known to arrive before any absence is read.
rd_move 405 107; sleep 0.4; rd_shot s1-early
at_most "0.4 s on the tinted gutter: no card yet (card px)" 0 "$(px "$(rd_diff_in s0-parked s1-early $CARD)")"
sleep 1.2; rd_shot s2-rested
more_than "1.6 s on the tinted gutter: the card shows (card px)" 2000 "$(px "$(rd_diff_in s0-parked s2-rested $CARD)")"

# The controls: on the same line's text, the card goes and does not come
# back, since it is asked for on the tint only; off every tint, nothing.
rd_move 600 107; sleep 1.6; rd_shot s3-on-text
at_most "the pointer on the line's text: no card (card px)" 0 "$(px "$(rd_diff_in s0-parked s3-on-text $CARD)")"
rd_move 405 84; sleep 1.6; rd_shot s4-untinted
at_most "the pointer on an unchanged line's gutter: no card (card px)" 0 "$(px "$(rd_diff_in s0-parked s4-untinted $CARD)")"

# Back on the tint: the card the controls hid comes back.
rd_move 405 107; sleep 1.6; rd_shot s5-again
more_than "back on the tinted gutter: the card shows again (card px)" 2000 "$(px "$(rd_diff_in s0-parked s5-again $CARD)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

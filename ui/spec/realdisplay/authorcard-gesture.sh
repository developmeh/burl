#!/usr/bin/env bash
# realdisplay: case
# The changes view's author card (plan 411, ID1-NAMES), driven by a real
# pointer: resting on a changed line's tint for a second shows who wrote
# it, and the pointer anywhere else shows nothing.
#
# The setup is `seen-view-author-you`'s: Welcome a release checklist,
# saved; the switch on; a second write by line identity (scripted, because
# the write is not the gesture under test); the changes view on. Every
# write is this burl-ui's on "lenovo", so the card reads "you . lenovo".
#
# ## The ruler
#
# The card is measured in its own rectangle, (520, 146) 300x28 when the
# pointer rests at (520, 128) on "Write the changelog from the merge
# bodies" (the render scenario pins the same box). Every reading compares
# that rectangle against the frame taken with the pointer parked on the
# page below the text, so "nothing shown" is 0 px and a card is thousands.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo
OLD='# Release checklist\n- [ ] Tag v1.64.0\n- [ ] Write the changelog\n- [ ] Push to sr.ht\n\nShip after the check is green.'
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:$OLD,paste,escape,save,enable-changes,remote-remove:3,remote-set:2:- [ ] Write the changelog from the merge bodies,remote-insert:0:- [ ] Run just check,toggle-changes"
export RD_WINDOW=1280x800

CARD="300 28 520 146" # w h x y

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
rd_move 520 300; sleep 1.6; rd_shot a0-parked

# Presence first, so input is known to arrive before any absence is read.
rd_move 520 128; sleep 0.4; rd_shot a1-early
at_most "0.4 s on the changed line: no card yet (card px)" 0 "$(px "$(rd_diff_in a0-parked a1-early $CARD)")"
sleep 1.2; rd_shot a2-rested
more_than "1.6 s on the changed line: the card shows (card px)" 2000 "$(px "$(rd_diff_in a0-parked a2-rested $CARD)")"

# The controls: off the tint, the card goes, and a struck old version (a
# removed row) never shows one.
rd_move 520 300; sleep 1.6; rd_shot a3-off-tint
at_most "the pointer off the tint: the card is gone (card px)" 0 "$(px "$(rd_diff_in a0-parked a3-off-tint $CARD)")"
rd_move 520 107; sleep 1.6; rd_shot a4-old-version
at_most "the pointer on the struck old version: no card (card px)" 0 "$(px "$(rd_diff_in a0-parked a4-old-version $CARD)")"

# Back on the line: the card the controls hid comes back.
rd_move 520 128; sleep 1.6; rd_shot a5-again
more_than "back on the changed line: the card shows again (card px)" 2000 "$(px "$(rd_diff_in a0-parked a5-again $CARD)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# A real press on the REFLOW header while the caret is in the body collapses the
# section and leaves the editor where it is (plan 285; #493's chevron).
#
# The header is not one of the section's controls to `#in_context_controls?`
# before this change, so the press was a click-away: the editor was left, REFLOW
# stopped being drawn in `Mode::Tree`, and nothing collapsed. The render
# scenario context-section-controls-collapsed reached the frame through a
# scripted `click:`, which skips that routing.
#
# Setup: Getting started, edited (Ctrl+E). Geometry is read off a render of this
# script at 1280x800 in the editor: REFLOW's header row is y 282..303 at
# x 1060..1280 and its two button rows follow, to 349; its chevron is at x 1066.
# The caret's body strip [410,34,640,22] shows the editor is still the caret's.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,down,save"
export RD_WINDOW=1280x800

HEADER_X=1100; HEADER_Y=292
CONTROLS="220 54 1060 304"   # w h x y: REFLOW's two button rows
CHEVRON_BAND="220 22 1060 282"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle

rd_chord ctrl e; rd_shot e0
rd_shot e0b
at_most "editing, the frame is still (controls band vs itself)" 0 "$(px "$(rd_diff_in e0 e0b $CONTROLS)")"

# The press, left button, on the REFLOW header.
rd_click $HEADER_X $HEADER_Y; rd_shot c1
more_than "the press collapses REFLOW: its button rows go (controls band)" 0 "$(px "$(rd_diff_in e0 c1 $CONTROLS)")"

# Typing still lands in the body: the editor was not left. A typed letter
# draws in the body strip only if the caret is there.
rd_key x; rd_shot t1
more_than "the editor is still the caret's: a typed key draws (body strip)" 0 "$(px "$(rd_diff_in c1 t1 640 140 410 34)")"

# Again: it opens again.
rd_click $HEADER_X $HEADER_Y; rd_shot c2
more_than "a second press opens it (controls band)" 0 "$(px "$(rd_diff_in c1 c2 $CONTROLS)")"

[ -n "${RD_KEEP:-}" ] && cp "$RD_WORK"/*.png "$RD_KEEP"/
# No rd_control_input: its Down moves the tree selection and means nothing in the editor; the presses and the typed key above are the positive controls.
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

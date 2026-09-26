#!/usr/bin/env bash
# realdisplay: case
# The footer's menu trigger, driven by a real pointer (#571 slice 2).
# Run it with `just realdisplay`.
#
# By lane-571 (burl-92), measured on the old footer (1307f63e) and on
# slice 2's FooterSurface: the four frames were 0 px apart between the
# two, so the trigger's rectangle and behaviour survived the move to the
# kit. Committed as a case by lane-realdisplay, which added the
# assertions: the scratch original only saved PNGs and was compared by
# hand with diff-pixels.sh.
#
# ## What it asserts, and the numbers it was built from
#
# At 800x450 the trigger is `FooterSurface.menu_rect`, {0, 431, 64, 19},
# so it is clicked at (32, 440). Measured by lane-571 as AE pixel counts:
#
#     boot -> trigger clicked          11122   the File menu opens
#     boot -> trigger clicked again     1216   it closes; the 1216 is the
#                                              raygui button's hover state
#     again -> file zone clicked        1216   the hover clears; nothing opens
#
# So: the first click moves far more than a hover can (> 5000), a second
# click brings the frame back to within a hover of boot (< 3000), and a
# click in the file zone at (300, 440) -- the absence control, the same
# footer, not the trigger -- opens nothing (< 3000).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

OPEN_AT_LEAST=5000
HOVER_AT_MOST=3000

check_px() { # description, more|less, threshold, count
  # rd_diff prints "11122 (0.0308944)": the AE count, then its ratio.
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
rd_shot s0-boot
echo

rd_click 32 440;  rd_shot s1-menu-clicked
check_px "a real click on the footer trigger opens the menu" more "$OPEN_AT_LEAST" "$(rd_diff s0-boot s1-menu-clicked)"

rd_click 32 440;  rd_shot s2-menu-clicked-again
check_px "a second click closes it (a hover away from boot)" less "$HOVER_AT_MOST" "$(rd_diff s0-boot s2-menu-clicked-again)"

rd_click 300 440; rd_shot s3-file-zone-clicked
check_px "a click in the file zone opens nothing (control)" less "$HOVER_AT_MOST" "$(rd_diff s2-menu-clicked-again s3-file-zone-clicked)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# #457's footer count ("1 marked line"), clicked with a real pointer while
# the tree has the keyboard -- the situation Paul reported: the number on
# screen and the note it counts not selected. The scenario
# `marked-line-walk` drives `goto-next-marked-line` by name (#464), so it
# never asked whether a click reaches it.
#
# Measured 2026-10-14: on master 1922768e this click changed 0 tree pixels
# -- `PressRoute.tree_press` had no footer arm, so a left press in
# Mode::Tree never reached `#handle_click`. Found while plan 409 slice 4's
# `changes` chip, in the same footer, was dropped the same way, and the
# chip will take the same `ClickFooter` arm.
#
# The setup is `marked-line-walk`'s, without the walk: a conflict marked on
# Welcome's line, then the selection moved two rows away.
#
# ## The ruler
#
# The count's x moves with the filename's width, which is why the scenario
# drives the action (#464). Here it is found: the file details' rightmost
# ink on the footer's text rows, and the count is the end of that string.
# The background reads `grey96` in ImageMagick's txt output, not
# `srgb(245,245,245)`; a ruler that filtered only the latter found "ink"
# to the crop's edge (x 899), and clicked empty footer. So the ruler is
# checked: it must stop well short of the chips.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:base line,paste,escape,edit-body,select-all,clipboard:mine at the desk,paste,remote-write:0:theirs on the train,escape,down,down"
export RD_WINDOW=1280x800

FOOTER_Y=790
TREE="380 760 0 0"   # w h x y

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
ink_right() { # shot: the rightmost non-background pixel in x 72-899, rows 784-796
  convert "$RD_WORK/$1.png" -crop "828x13+72+784" +repage txt:- 2>/dev/null |
    awk -F'[,:]' '!/^#/ && !/grey96/ && !/srgb\(245,245,245\)/ && !/srgb\(244,244,244\)/ { if ($1 + 72 > m) m = $1 + 72 } END { print m + 0 }'
}

rd_start
rd_assert_hold_margin
rd_control_idle
# Input proven BEFORE the walk: a Down and an Up return the selection to
# where the setup left it, and after the walk the body has the keys.
rd_control_input
sleep 7   # the autosave the setup armed lands, so the save state is still
rd_shot m0
echo

rd_check_eq "setup: one line is marked" 1 "$(rd_sql "SELECT count(*) FROM write_conflicts")"
end=$(ink_right m0)
more_than "the ruler found the file details' end" 100 "$end"
at_most "and it stops short of the chips" 600 "$end"
rd_note "the file details end at x $end; clicking the count at ($(( end - 20 )), $FOOTER_Y)"

# The absence control: the same footer row, on the filename.
rd_click 90 "$FOOTER_Y"; rd_shot m1
at_most "a click on the filename changes no tree pixel" 0 "$(px "$(rd_diff_in m0 m1 $TREE)")"

rd_click $(( end - 20 )) "$FOOTER_Y"; rd_shot m2
more_than "a real click on the count walks the tree to the marked note (px)" 2000 "$(px "$(rd_diff_in m1 m2 $TREE)")"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

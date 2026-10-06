#!/usr/bin/env bash
# realdisplay: case
# A `burl://` link with a line, clicked with a real pointer (#458's
# follow, and plan 188 slice 3's press latch). Run it with
# `just realdisplay`.
#
# The follow happens on the PRESS and enters the editor at the cited
# line, in another note's layout, while the button is still down. Before
# lane-follow nothing swallowed the rest of that hold, so it dragged a
# selection from the cited line to wherever the pointer sat in the new
# note. Found on an embed card's header (card-follow-gesture.sh). This
# is the same path reached from a `burl://` link, which
# `follow-link:`-driven scenarios cannot see: a script step is one frame,
# and the drag needs the next one.
#
# ## The fixture
#
# `Getting started` is rewritten, through its block, to a markdown line
# whose only link is `burl://note/<A nested note>#L4`. Line 4 there is
# "It also points at [[Getting started]] ...". `BURL_UI_SCRIPT` selects
# the note. The link's rectangle is read off the boot frame, as the pixels
# drawn in the link's ink, rather than written down. A guessed coordinate
# that missed would click plain text, and "no selection" would then pass
# on nothing.
#
# ## What it asserts
#
# - The link is found on the boot frame (a presence check for the
#   coordinate itself).
# - The click follows: the body pane changes far more than a hover can.
# - The hold after it selects nothing in the source note. The measure is
#   pixels of the selection band's colour in the body pane, as in
#   card-follow-gesture.sh: about 10000 when the drag happened, a few
#   hundred of link ink when it did not, so the threshold is 2000.
# - Alt+Left comes back (tree and body panes).
#
# ## Measured, 2026-10-06, both arms on this case
#
#   master dd7a578c   follows 50372 px, selection 8899 px  -> FAIL: the bug
#   lane-follow       follows 42852 px, selection  148 px  -> PASS
#
# On master the hold selected from the start of line 4 up to the pointer
# over the heading. The bug predates slice 3 for this path; the latch in
# `App#handle_click` fixes both.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SEED_SQL="UPDATE blocks SET text = 'Read burl://note/0de00000000000000000000000000004#L4 for the line.' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'"
export BURL_UI_SCRIPT="expand-all,down"
export RD_WINDOW=1280x800

FOLLOW_AT_LEAST=20000
BACK_AT_MOST=1500
SELECTION_AT_MOST=2000
PANES="1060 780 0 0"
LINK_INK="rgb(0,121,241)"
SELECTION_INK="rgb(102,191,255)"

check_px() { # description, more|less, threshold, "count (ratio)"
  local verdict n=${4%% *}
  n=${n%%.*}
  if [ "$2" = more ]; then
    [ "$n" -gt "$3" ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  else
    [ "$n" -lt "$3" ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  fi
  printf '  %-4s %-60s %s px (want %s than %s)\n' "$verdict" "$1" "$n" "$2" "$3"
}
keep() { [ -n "${RD_KEEP:-}" ] && mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/; return 0; }
rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1; }
ink_count() { # capture, colour: pixels of that colour in the body pane
  magick "$RD_WORK/$1.png" -crop 680x780+380+0 +repage -fill black -fuzz 6% +opaque "$2" \
    -fill white -opaque "$2" -format "%[fx:mean*w*h]" info: 2>/dev/null
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1
rd_shot b0-boot

# The link's rectangle, off the boot frame: its ink's bounding box in the
# body pane's first rows, as WxH+X+Y relative to the crop.
box=$(magick "$RD_WORK/b0-boot.png" -crop 680x120+380+0 +repage -fill black -fuzz 6% +opaque "$LINK_INK" \
  -fill white -opaque "$LINK_INK" -format "%@" info: 2>/dev/null)
w=${box%%x*}; rest=${box#*x}; h=${rest%%+*}; rest=${rest#*+}; x=${rest%%+*}; y=${rest#*+}
found=no; [ "${w:-0}" -gt 100 ] 2>/dev/null && found=yes
rd_check_eq "the burl:// link is drawn on the boot frame (box $box)" yes "$found"
[ "$found" = yes ] || { keep; rm -rf "$cfg"; exit 1; }
lx=$(( 380 + x + w / 2 )); ly=$(( y + h / 2 ))
rd_note "clicking the link at ($lx,$ly)"

DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$lx" "$ly"; sleep 0.5
rd_shot b1-parked
rd_click "$lx" "$ly"; rd_shot b2-followed
check_px "a click on the burl:// link follows it" more "$FOLLOW_AT_LEAST" "$(rd_diff b1-parked b2-followed)"
check_px "...and the hold after it selects nothing in the source" less "$SELECTION_AT_MOST" "$(ink_count b2-followed "$SELECTION_INK")"
rd_chord alt Left; rd_shot b3-back
check_px "Alt+Left comes back" less "$BACK_AT_MOST" "$(rd_diff_in b1-parked b3-back $PANES)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

keep
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

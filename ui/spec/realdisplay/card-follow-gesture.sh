#!/usr/bin/env bash
# realdisplay: case
# Following an embed card with a real pointer and a real Alt+Left (plan
# note 188, slice 3; frames S3-2 to S3-4). Run it with `just realdisplay`.
#
# The render scenarios `transclusion-follow-*` drive the same gestures
# through `BURL_UI_SCRIPT`, which dispatches into `build_actions` and
# calls `#handle_click` directly. They cannot see raylib's mouse and
# keyboard pipeline: whether a held press on the header's title text
# reaches the hit test, and whether a real Alt+Left reaches
# `nav-back`. This case is that half.
#
# ## The fixture, and why every coordinate is a scenario's own
#
# `transclusion-card-link-colour`'s seed, at that scenario's 1280x800:
# `Getting started` holds three cards, each quoting a line that links a
# note nobody wrote and [[Welcome]]. Its golden puts the first card's
# header title at (440,103), that card's live [[Welcome]] at (780,128),
# its dead link at (610,128), and the fence card's code-row [[Welcome]]
# at (785,194). `BURL_UI_SCRIPT` does the setup (expand, select the
# host) and the gestures below are the only real events.
#
# ## What it asserts, as pixel counts between captures
#
# - A follow (header, live link, code-row link) replaces the body pane,
#   so it moves far more than a hover can (> FOLLOW_AT_LEAST).
# - Alt+Left after each follow comes back to the frame before the click
#   (< BACK_AT_MOST from it in the tree and body panes; see PANES).
# - Hovering the header changes only the footer (S3-2's "A nested note -
#   line 4"); hovering plain card text, the absence control, changes
#   nothing that a pointer move alone would not (< HOVER_AT_MOST).
# - A click on the dead link follows nothing: the cards below the host's
#   paragraph do not move (< HOVER_AT_MOST; see CARDS).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SEED_SQL="$(cat ../render/seed/transclusion-card-link-colour.sql)"
export BURL_UI_SCRIPT="expand-all,down"
export RD_WINDOW=1280x800

FOLLOW_AT_LEAST=20000
BACK_AT_MOST=1500
HOVER_AT_MOST=1500
# The tree and body panes, without CONTEXT and the footer: a follow into
# the source enters its editor, and leaving it flushes -- which re-syncs
# links the seed rewrote through `blocks` without touching `links`, so
# BACKLINKS loses a stale row, and the footer reads "unsaved". Measured:
# 5248 px of BACKLINKS on the first return, 0 on the later ones.
PANES="1060 780 0 0"
# The body pane below the host's own paragraph: a click on a dead link
# falls through to the ordinary click, which puts the reading caret (#476)
# in the host's text above the cards and takes focus off the tree.
CARDS="680 700 380 80"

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

# AE pixels between two captures inside one rectangle (W H X Y).
rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1; }

park() { # x y: move the pointer and let a frame see it
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"
  sleep 0.5
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

# Hover: the header title against plain card text (the absence control).
park 600 150; rd_shot h0-plain
park 900 128; rd_shot h1-plain-again
check_px "hovering plain card text changes nothing (control)" less "$HOVER_AT_MOST" "$(rd_diff h0-plain h1-plain-again)"
park 440 103; rd_shot h2-header
check_px "hovering the header title changes the footer" more 100 "$(rd_diff h1-plain-again h2-header)"
check_px "...and only a footer's worth" less "$HOVER_AT_MOST" "$(rd_diff h1-plain-again h2-header)"

# The header follows to the source line; Alt+Left comes back.
rd_click 440 103; rd_shot f1-header-followed
# The press follows; the rest of the held gesture must not drag a
# selection in the source note (measured before the latch: "It also points
# at ..." through "draw," selected). The cited line drawn unselected is
# what S3-4 draws: a caret at column 0 and no highlight.
# Counted as pixels of the selection band's colour in the body pane:
# 10269 on the frame that had the bug, 338 on a host frame with no
# selection at all (link ink inside the fuzz), hence 2000.
sel=$(magick "$RD_WORK/f1-header-followed.png" -crop 680x780+380+0 +repage -fill black -fuzz 6% +opaque "rgb(102,191,255)" -fill white -opaque "rgb(102,191,255)" -format "%[fx:mean*w*h]" info: 2>/dev/null)
check_px "...and the hold after it selects nothing in the source" less 2000 "${sel%%.*}"
check_px "a click on the header title follows to the source" more "$FOLLOW_AT_LEAST" "$(rd_diff h2-header f1-header-followed)"
rd_chord alt Left; rd_shot f2-back
check_px "Alt+Left comes back to the host" less "$BACK_AT_MOST" "$(rd_diff_in h2-header f2-back $PANES)"

# A live link inside the card follows to its note; Alt+Left comes back.
park 780 128; rd_shot l0-before
rd_click 780 128; rd_shot l1-link-followed
check_px "a click on a card's live link follows it" more "$FOLLOW_AT_LEAST" "$(rd_diff l0-before l1-link-followed)"
rd_chord alt Left; rd_shot l2-back
check_px "Alt+Left comes back from it" less "$BACK_AT_MOST" "$(rd_diff_in l0-before l2-back $PANES)"

# A link in a fence card's code row is a link too.
park 785 194; rd_shot c0-before
rd_click 785 194; rd_shot c1-code-link-followed
check_px "a click on a code-row link follows it" more "$FOLLOW_AT_LEAST" "$(rd_diff c0-before c1-code-link-followed)"
rd_chord alt Left; rd_shot c2-back
check_px "Alt+Left comes back from it" less "$BACK_AT_MOST" "$(rd_diff_in c0-before c2-back $PANES)"

# The dead link follows nothing (absence control for the follows above).
park 610 128; rd_shot d0-before
rd_click 610 128; rd_shot d1-dead-clicked
check_px "a click on a link dead in the source follows nothing" less "$HOVER_AT_MOST" "$(rd_diff_in d0-before d1-dead-clicked $CARDS)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

if [ -n "${RD_KEEP:-}" ]; then
  mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/
fi
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# A real double-click on a word in the body editor selects that word
# (#231; #428's third first case). Asserted through the database: the
# word is typed over and saved, so a selection is the difference between
# "D2 z spike." and a z landing inside or beside "tree".
#
# #231 was green in every render scenario: `BURL_UI_SCRIPT` reaches
# `#select_word_on_double_click!` without raylib's mouse, so it never met
# the frames that follow a real second press, which dragged the selection
# back to a caret. The latch in `#update_edit_body` is what fixed it.
#
# The double-click is driven here rather than with `rd_click`, whose
# 0.5 s settle after each press is longer than the 0.4 s window
# (`RaylibWidgets::DoubleClick::DEFAULT_WINDOW`): two presses held 0.1 s,
# 0.1 s apart, 0.2 s press to press. Each hold still spans a frame at the
# idle pacer's 66 ms.
#
# The control is the same two presses 0.6 s apart, outside the window:
# no word is selected, so the z lands inside the word. It shows the
# database assertion can fail on this geometry, which a pass alone cannot.
#
# Geometry, read off `context-backlinks`' 800x450 frame (Getting started,
# edit mode, caret at the start): "D2 tree spike." at y 18, "tree" at
# about x 446-476.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,down,edit-body"
export RD_WINDOW=800x450
WORD_X=460; WORD_Y=18

# Two presses at the word, GAP seconds apart between the first release
# and the second press.
press_twice() { # gap
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$WORD_X" "$WORD_Y"
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousedown --window "$RD_WIN" 1; sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mouseup   --window "$RD_WIN" 1; sleep "$1"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousedown --window "$RD_WIN" 1; sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mouseup   --window "$RD_WIN" 1; sleep 0.5
}

# One run, in a subshell of its own: a fresh window, two presses GAP
# apart, a z, Ctrl+S, and the note's text as the database has it, printed
# as the ONLY line on stdout. Everything else goes to stderr, or `$(...)`
# would capture rd_start's notes as the answer.
typed_over() { # gap
  (
    {
      rd_start
      id=$(rd_sql "SELECT id FROM notes WHERE title = 'Getting started'")
      [ "$(rd_sql "SELECT text FROM blocks WHERE note_id = $id")" = "D2 tree spike." ] \
        || rd_die "Getting started does not read 'D2 tree spike.' before the gesture"
      press_twice "$1"
      rd_key z
      rd_chord ctrl s
      sleep 2
      kill -0 "$RD_APP_PID" 2>/dev/null || rd_die "burl exited during the gesture"
    } >&2
    rd_sql "SELECT text FROM blocks WHERE note_id = $id"
  )
}

control=$(typed_over 0.6)
case "$control" in
  "D2 tree spike.") rd_die "CONTROL: the z typed after two slow presses never reached the database, so this run cannot tell a selection from nothing" ;;
  "D2 z spike.") rd_die "CONTROL: two presses 0.6 s apart selected the word, so the window this case relies on is not what it assumes" ;;
esac
rd_note "CONTROL (presses 0.6 s apart, outside the window): saved as '$control' -- no word selected, the z went in at the caret"

got=$(typed_over 0.1)
[ "$got" = "D2 z spike." ] || rd_die "a real double-click on 'tree' did not select it: saved as '$got', want 'D2 z spike.'"
echo "ok: a real double-click selected 'tree', and the z typed over it (saved as '$got')"

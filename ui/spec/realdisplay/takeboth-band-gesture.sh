#!/usr/bin/env bash
# realdisplay: case
# TAKEBOTH (plan 2052, REVIEW 2242): the merge band's keyboard and caret,
# with real keys. Paul ruled on exactly this (item 3: moving the caret out
# of the band keeps the merge; only Esc puts the line back), and a
# scripted scenario cannot reach it: `BURL_UI_SCRIPT` dispatches into
# `App#build_actions` and never through raylib's key and character
# input, so `write-conflict-take-both-kept` drives `editor-down` by name.
#
# Setup by script, the gestures by hand (the real-display method): a
# note "before / mine at the desk / after" whose middle line collided
# with "theirs on the train", the card unfolded, and "Take both" pressed.
# The editor then holds the band on rows 1-2, the caret at the end of
# mine, and a line above it for Up to reach.
#
# Two launches of the same setup:
#
#   A. Type "z" into the band, then press Up from its first line. The
#      conflict must be answered `edited`, and the note must hold the
#      typed text and the version sent.
#   B. The control: press Esc instead. The conflict must stay open, and
#      the version sent must not be in the note once the autosave lands.
#
# A's typed character is its own input control: it must change the band
# by more than the idle control moves on its own. The conflict is read
# as still open after it and before Up, so the answer is Up's.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23
export BURL_UI_SCRIPT='expand-all,edit-body,select-all,clipboard:before\nbase line\nafter,paste,escape,edit-body,select-all,clipboard:before\nmine at the desk\nafter,paste,remote-write:1:theirs on the train,body-conflict:0,line-conflict-take-both'
export RD_WINDOW=1280x800

BAND="640 60 400 50"   # w h x y: the band's two rows, under the strip
OPEN="SELECT count(*) FROM write_conflicts WHERE resolved_at IS NULL"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
alive() { local a=no; [ -e "/proc/$RD_APP_PID" ] && a=yes; rd_check_eq "$1" yes "$a"; }

# --- A: type into the band, then Up out of it --------------------------
echo "A: type, then Up at the band's edge"
rd_start
rd_assert_hold_margin
rd_control_idle
rd_check_eq "setup: one conflict, open" 1 "$(rd_sql "$OPEN")"
rd_shot a0
rd_key z
rd_shot a1
more_than "a real 'z' typed into the band changed it (px)" "$(px "$RD_IDLE_DELTA")" "$(px "$(rd_diff_in a0 a1 $BAND)")"
rd_check_eq "typing inside the band answers nothing" 1 "$(rd_sql "$OPEN")"
rd_key Up
rd_check_eq "Up out of the band answers the conflict 'edited'" edited \
  "$(rd_sql_until "SELECT group_concat(resolution) FROM write_conflicts" edited 10)"
rd_check_eq "the note holds what was typed and the version sent" 2 \
  "$(rd_sql_until "SELECT count(*) FROM blocks WHERE text IN ('mine at the deskz', 'theirs on the train')" 2 10)"
alive "the app is alive after A"
idle_a=$RD_IDLE_DELTA
rd_cleanup

# --- B: the control, Esc puts the line back -----------------------------
echo
echo "B: the control, Esc"
rd_start
rd_assert_hold_margin
rd_control_idle
rd_check_eq "setup: one conflict, open" 1 "$(rd_sql "$OPEN")"
rd_shot b0
rd_key Escape
rd_shot b1
more_than "a real Esc changed the band (px)" "$(px "$RD_IDLE_DELTA")" "$(px "$(rd_diff_in b0 b1 $BAND)")"
rd_check_eq "Esc leaves the conflict open" 1 "$(rd_sql "$OPEN")"
rd_check_eq "and the version sent is not in the note once saved" 0 \
  "$(rd_sql_until "SELECT count(*) FROM blocks WHERE text = 'theirs on the train'" 0 12)"
rd_check_eq "and mine is back as it was" 1 "$(rd_sql "SELECT count(*) FROM blocks WHERE text = 'mine at the desk'")"
alive "the app is alive after B"

rm -rf "$cfg"
echo
echo "idle controls were $idle_a px (A) and $RD_IDLE_DELTA px (B)."
exit "$RD_RC"

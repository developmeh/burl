#!/usr/bin/env bash
# realdisplay: case
# Plan 186 slice 9: Decorate mode under a real pointer and real keys.
#
# The render scenarios drive the actions straight (`decorate-pick`,
# `decorate-climb`, `bind-commit`), so they never ask what a real press
# or a real key reaches. This does, on the four things only input can
# show:
#
#   1. A press-and-drag on the 2 px divider picks it and does NOT move
#      it: `#drive_splitters!` runs before the mode dispatch and is gated
#      on `#decorating?`. The tree pane's pixels are the witness.
#   2. `]` over a BACKLINKS row climbs: the mode line changes.
#   3. A click on a shader row and a click on Bind write the row, read
#      back off the database.
#   4. Esc twice leaves; `Down` does nothing while decorating and moves
#      the tree selection after, which shows the mode really changed.
#
# And burl-ff's D2 and D1 (note 390), which need a SECOND process on the
# file: an outside delete reaches the open panel's list, and a Bind under
# an outside write lock is refused in the footer. Both arms are red on the
# build before the fix and green after.
#
# Usage: BURL_UI=$(nix build --no-link --print-out-paths .#burl-ui)/bin/burl-ui \
#          ui/spec/realdisplay/decorate-gesture.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
# Frame DM0's world with three shaders in the file (decorate-bind-panel),
# and the mode entered by its only door before the flip, the action.
export BURL_UI_SEED_SQL="$(cat ../render/seed/decorate-bind-panel.sql)"
export BURL_UI_SCRIPT="expand-all,down,decorate"
export RD_WINDOW=1280x800

# Geometry, from the decorate-* manifests at 1280x800.
DIVIDER="383 300"
BACKLINK_ROW="1120 112"
GRAIN_ROW="470 339"
BIND_BUTTON="662 452"
TREE="370 760 0 0"
# The divider's own column, right of where the name tag ends (x 374):
# the outline is drawn on the divider wherever it is, so a moved divider
# moves ink here and a tag appearing or going does not.
DIVCOL="8 700 376 40"
MODE_LINE="1065 16 72 782"
PANEL="362 226 419 249"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-60s %s px (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-60s %s px (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-60s %s px (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-60s %s px (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
drag() { # x1 y1 x2 y2: press, move in five steps, release -- a real drag
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"
  for k in 1 2 3 4 5; do
    DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" $(( $1 + ($3 - $1) * k / 5 )) $(( $2 + ($4 - $2) * k / 5 ))
    sleep 0.06
  done
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mouseup --window "$RD_WIN" 1; sleep 0.5
}
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; sleep 0.5; }

rd_start
rd_assert_hold_margin
rd_control_idle
# The standard input control drives `Down` in the tree, which this mode
# deliberately swallows -- so the input control here is the hover: moving
# the pointer onto the divider must change the frame (outline and tag).
park 700 400; rd_shot c0
park $DIVIDER; rd_shot c1
more_than "CONTROL (input): hovering the divider outlines it" 1000 "$(px "$(rd_diff c0 c1)")"

# 1. press-and-drag on the divider: a pick, not a drag.
drag 383 300 470 300; rd_shot p1
more_than "a press on the divider opens the bind panel" 5000 "$(px "$(rd_diff_in c1 p1 $PANEL)")"
at_most "...and the drag did not move the divider (its column unchanged)" 0 "$(px "$(rd_diff_in c1 p1 $DIVCOL)")"

# 2. Esc closes the panel; ] over a BACKLINKS row climbs.
rd_key Escape; park $BACKLINK_ROW; rd_shot k0
rd_key bracketright; rd_shot k1
more_than "] climbs: the mode line changes" 50 "$(px "$(rd_diff_in k0 k1 $MODE_LINE)")"

# The outside writer for D2 and D1: ONE sqlite3 connection, opened here and
# held to the end. Not `rd_sql`, which opens and closes per call -- and a
# read-write connection closing on a live .burl deletes the app's -wal and
# -shm underneath it (ls -l /proc/<pid>/fd shows them "(deleted)"), after
# which the app sees no outside write again and later arms measure nothing.
# Measured here: the first `rd_sql` write was followed and every one after
# it was not. Reads go through `ro_sql`, which cannot do that.
coproc OUTSIDE { stdbuf -oL sqlite3 "$RD_DB"; }
outside_sql() { # sql -- returns once the connection has run it
  printf '%s;\nSELECT %s;\n' "$1" "'outside-sync'" >&"${OUTSIDE[1]}"
  local line; while read -t 20 -r line <&"${OUTSIDE[0]}"; do [ "$line" = outside-sync ] && return 0; done
  rd_die "the outside sqlite3 connection did not answer: $1"
}
ro_sql() { sqlite3 "file:$RD_DB?mode=ro" "$1"; }

# D2 (burl-ff, note 390): a shader deleted by another process while the
# panel is open leaves the list (the panel re-reads on a data_version
# change). The control is the same panel with no delete.
park $DIVIDER; rd_click $DIVIDER; rd_shot l0; sleep 1; rd_shot l1
at_most "D2 control: the open panel is still" 50 "$(px "$(rd_diff_in l0 l1 $PANEL)")"
outside_sql "DELETE FROM shaders WHERE name = 'wobble'"
sleep 1; rd_shot l2
more_than "D2: an outside delete takes the shader off the list" 200 "$(px "$(rd_diff_in l1 l2 $PANEL)")"
# Put it back, so the panel the later arms click is the three-shader one
# their coordinates were measured on -- and SEE it come back, which is
# also the proof the app still shares the outside connection's WAL.
outside_sql "INSERT INTO shaders (name, source) VALUES ('wobble', '#version 330')"
sleep 1; rd_shot l3
at_most "D2: ...and an outside insert puts it back (the panel as it opened)" 50 "$(px "$(rd_diff_in l1 l3 $PANEL)")"
rd_key Escape

# D1 (burl-ff, note 390): Bind while ANOTHER process holds the write lock
# is refused -- and the refusal must be seen. The footer is captured every
# 0.5 s for 9 s (the refusal waits out SQLite's busy timeout, then lives
# its status frames); some capture must differ from the mode line. The
# lock is the outside connection's, released by its COMMIT.
park $DIVIDER; rd_click $DIVIDER; rd_click $GRAIN_ROW; rd_shot b0
outside_sql "BEGIN IMMEDIATE"
rd_click $BIND_BUTTON
seen=0
for i in $(seq 1 18); do
  rd_shot "b$i"
  d=$(px "$(rd_diff_in b0 "b$i" $MODE_LINE)")
  [ "$d" -gt "$seen" ] && seen=$d
  sleep 0.5
done
outside_sql "COMMIT"
more_than "D1: a Bind refused under a held lock says so in the footer" 300 "$seen"
rd_check_eq "D1: ...and writes nothing" "" "$(ro_sql "SELECT shader FROM bindings WHERE region = 'divider'")"
at_most "D1: ...and leaves the panel as it was (a refusal is not a close)" 50 "$(px "$(rd_diff_in b0 b18 $PANEL)")"
rd_key Escape

# 3. a real bind: pick the divider, click grain, click Bind.
park $DIVIDER; rd_click $DIVIDER; rd_click $GRAIN_ROW; rd_click $BIND_BUTTON
rd_check_eq "Bind writes the binding" grain "$(ro_sql "SELECT shader FROM bindings WHERE region = 'divider'")"

# 4. leave: Down is swallowed while decorating, and moves the tree after.
park 700 400; rd_shot d0; rd_key Down; rd_shot d1
at_most "Down does nothing while decorating" 200 "$(px "$(rd_diff_in d0 d1 $TREE)")"
rd_key Escape; rd_shot e0; rd_key Down; rd_shot e1
more_than "after Esc, Down moves the tree selection (the mode was left)" 1000 "$(px "$(rd_diff_in e0 e1 $TREE)")"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"
if [ -n "${RD_KEEP:-}" ]; then mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/; fi
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

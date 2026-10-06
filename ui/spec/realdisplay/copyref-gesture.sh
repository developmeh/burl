#!/usr/bin/env bash
# realdisplay: case
# Plan 188 slice 4, Copy reference > as embed, driven by real keys and a
# real pointer. Run it with `just realdisplay`.
#
# `BURL_UI_SCRIPT` reaches `copy-note-ref-embed` by name, so the render
# scenarios prove what the action writes. They cannot prove the two
# doors to it: Ctrl+Shift+C (a split of the nav-mode Ctrl+C branch, read
# off raylib's keyboard) and the submenu row (a real right-click and two
# real presses). This case drives both, and reads the X clipboard with
# xclip, which is where `RaylibWidgets::Clipboard.write` lands on a
# display.
#
# ## What it asserts
#
# 1. Ctrl+Shift+C with NO reading caret leaves the clipboard alone
#    (absence control: the row is absent then, and the chord must agree).
# 2. A click on "claim" in A nested note, then Ctrl+Shift+C: the clipboard
#    is `![[A nested note::<id>|Depth 2, with a bold claim, an italic]]`,
#    and <id> is that line's own `blocks.stable_id` in the database.
# 3. Plain Ctrl+C with the caret and no selection still copies nothing
#    (#476's "no selection leaves the clipboard alone"): the split did
#    not route Ctrl+C to the embed.
# 4. Right-click the note's tree row, press "Copy reference >", press
#    "as embed": the clipboard is the same embed.
#
# Coordinates at 800x450, from the render scenarios' own frames: the
# caret click is `read-caret-click`'s (402, 83); the open note's tree row
# is at y 75 (`copy-ref-embed-submenu`); that menu, opened at (60, 75),
# draws `Copy reference >` at y 163-185 and the submenu's `as embed` at
# x 231-325, y 207-229 (`copy-ref-embed-submenu.png`).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

command -v xclip >/dev/null || rd_die "xclip not on PATH -- the clipboard is the assertion here"

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
# Setup by script, gestures by hand: the selection on A nested note.
export BURL_UI_SCRIPT=expand-all,down,down,down

SENTINEL="not the embed"
clip_set() { printf '%s' "$1" | DISPLAY="$RD_DISP" xclip -selection clipboard -i; sleep 0.3; }
# Through a file, never a pipe (#233): an xclip that failed and an empty
# clipboard both read as "".
clip_get() {
  DISPLAY="$RD_DISP" timeout 5 xclip -selection clipboard -o >"$RD_WORK/clip.txt" 2>"$RD_WORK/clip.err"
  cat "$RD_WORK/clip.txt"
}
ctrl_shift_c() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" ctrl
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" shift
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" c
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" c
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" shift
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" ctrl
  sleep 0.5
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

line_id=$(rd_sql "SELECT stable_id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'")
[ ${#line_id} -eq 32 ] || rd_die "could not read the line's stable id from $RD_DB (got '$line_id')"
want="![[A nested note::${line_id}|Depth 2, with a bold claim, an italic]]"
rd_note "the line's id, read off the database: $line_id"

# A presence control for the clipboard instrument itself: what xclip sets,
# xclip reads back.
clip_set "$SENTINEL"
rd_check_eq "the clipboard instrument reads back what it set" "$SENTINEL" "$(clip_get)"

# 1. No caret: the chord copies nothing.
ctrl_shift_c
rd_check_eq "Ctrl+Shift+C with no reading caret copies nothing" "$SENTINEL" "$(clip_get)"

# 2. A caret on the line: the chord copies its embed.
rd_click 402 83
ctrl_shift_c
rd_check_eq "Ctrl+Shift+C copies the caret's line as an embed" "$want" "$(clip_get)"

# 3. Plain Ctrl+C, caret and no selection: still nothing.
clip_set "$SENTINEL"
rd_chord ctrl c
rd_check_eq "plain Ctrl+C with no selection still copies nothing" "$SENTINEL" "$(clip_get)"

# 4. The submenu row.
clip_set "$SENTINEL"
rd_click 60 75 3
rd_shot s4-menu
rd_click 120 174
rd_shot s4-submenu
rd_click 270 218
rd_check_eq "Copy reference > as embed copies the same embed" "$want" "$(clip_get)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

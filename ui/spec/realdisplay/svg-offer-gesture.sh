#!/usr/bin/env bash
# realdisplay: case
# Plan 418 slice 1b (frames 1b-1 to 1b-3, approved by Paul 2026-10-14):
# real input on the SVG picture offer. Run it with `just realdisplay`.
#
# The render scenarios reach the offer by named steps (`svg-offer-copy`,
# `svg-offer-skip`, a `click:` on the "+ copy" row). This case drives the
# panel and the row by real presses on a private Xvfb, which is what a
# person does, and reads the outcome off the notebook file itself.
#
# The world: `svg-pictures.svg` (the render fixture) is attached to
# Examples by `BURL_UI_SCRIPT`, so the offer is open at the first frame,
# with the two harness PNGs beside its folder (../wide, ../image) and a
# third picture nowhere. Geometry is the 1280x800 render scenarios':
# the panel at 400,240 480x300, its buttons at y 504-532 (Copy 408-636,
# Attach SVG only 644-872), and after a decline the "+ copy" row at
# y 172-194 in CONTEXT.
#
# ## What it asserts, in order
#
# 1. The offer is open at the start, and nothing is copied yet.
# 2. A click on "Attach SVG only" closes it and copies nothing.
# 3. A click on the "+ copy" row reopens it.
# 4. Esc closes it again and copies nothing.
# 5. The row again, then Enter: both pictures are attachments of Examples,
#    and the stored SVG names them by their attachment names (1b-6).
#
# Not covered, and said so: a real drag-and-drop of the SVG. xdotool has
# no XDND, and nothing on this host does; the render scenarios' `drop:`
# step reaches the same `drop_file!` by name.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

render=$(cd ../render && pwd)
cfg=$(mktemp -d)
world=$(mktemp -d)
mkdir -p "$world/fixture" "$world/wide" "$world/image"
cp "$render/fixtures/svg-pictures.svg" "$world/fixture/"
cp "$render/fixtures/wide-card.png" "$world/wide/"
cp "$render/fixtures/test-card.png" "$world/image/"
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SCRIPT="expand-all,down,down,edit-body,type:![Frame](svg-pictures.svg),escape,attach:$world/fixture/svg-pictures.svg"
RD_WINDOW=1280x800

# The panel's left border is at x=400; with the panel closed that pixel is
# the body pane's background. Read off a capture, never assumed.
offer_open() {
  rd_shot "probe" >/dev/null
  px=$(magick "$RD_WORK/probe.png" -format '%[fx:round(255*p{400,300}.r)],%[fx:round(255*p{400,300}.g)],%[fx:round(255*p{400,300}.b)]' info:)
  echo "    (pixel at 400,300: $px)" >&2
  [ "$px" = "80,80,80" ] && echo yes || echo no
}
pictures() {
  rd_sql "SELECT count(*) FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples') AND name LIKE '%-card.png'"
}

rd_start
rd_assert_hold_margin
rd_control_idle
sleep 1

rd_check_eq "the offer is open at the first frame" yes "$(offer_open)"
rd_check_eq "nothing is copied before any input" 0 "$(pictures)"

rd_click 758 518
rd_check_eq "a click on Attach SVG only closes the offer" no "$(offer_open)"
rd_check_eq "and copies nothing" 0 "$(pictures)"

rd_click 1120 182
rd_check_eq "a click on the + copy row reopens it" yes "$(offer_open)"

rd_key Escape
rd_check_eq "Esc closes it" no "$(offer_open)"
rd_check_eq "and copies nothing" 0 "$(pictures)"

rd_click 1120 182
rd_check_eq "the row reopens it again" yes "$(offer_open)"
rd_key Return
rd_check_eq "Enter closes it" no "$(offer_open)"
rd_check_eq "and both pictures are attachments of Examples" 2 "$(pictures)"
names=$(rd_sql "SELECT CASE WHEN instr(CAST(sqlar_uncompress(data, sz) AS TEXT), 'href=\"wide-card.png\"') > 0 AND instr(CAST(sqlar_uncompress(data, sz) AS TEXT), 'href=\"test-card.png\"') > 0 THEN 'yes' ELSE 'no' END FROM sqlar WHERE name LIKE '%svg-pictures.svg'" 2>/dev/null)
[ -n "$names" ] || names=$(rd_sql "SELECT 'unreadable'")
rd_check_eq "the stored SVG names them by their attachment names" yes "$names"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

echo "idle control was $RD_IDLE_DELTA px."
rm -rf "$cfg" "$world"
exit "$RD_RC"

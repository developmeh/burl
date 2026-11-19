#!/usr/bin/env bash
# realdisplay: case
# Plan 186 slice 10, C6: the shader editor's real keys and pointer. Its
# command keys are keymap rows (E on the bind panel; Escape, Ctrl+Enter
# and Ctrl+S in the editor; Enter and Tab in a new shader's name field),
# and BURL_UI_SCRIPT never reaches raylib's input, so no render scenario
# exercises them. Nor does any scenario turn a real wheel over the editor,
# which floats over the body: burl-support2's F2 was the body scrolling
# behind it.
#
# The world is se-editor-open's seed (grain, inkpool, wobble). The script
# picks the divider and selects grain; everything after is real input.
#
# 1. E opens grain in the editor. Typing "oops " ahead of #version and a
#    real Ctrl+Enter marks line 1 (the gutter tick, calibrated on the
#    goldens: 60 pixels per marked line, 0 unmarked). A real wheel over the
#    source and over the log. Ctrl+S writes the source. Escape goes back
#    to the bind panel, whose body must match the frame before E: the
#    editor closed and nothing behind it scrolled.
# 2. Down to "+ new shader", E opens it, a click on the name field, "ink"
#    typed over the selected name, Tab hands the keyboard to the source,
#    "x" typed there, Ctrl+S. The file then holds a shader named ink whose
#    source starts with x: the name went to the field and the x to the
#    source, never the other way round.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh
render=$(cd ../render && pwd)
cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_SHADER_LOG=$cfg/shader-failures.log
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(cat "$render/seed/se-editor-open.sql")"; export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all,down,decorate,decorate-pointer:383:300,decorate-pick,bind-down"
export RD_WINDOW=1280x800

# The gutter's error ticks in the source pane: Chrome.error, (207,97,112)
# under the default theme, measured on se-many-errors.png.
ticks() {
  magick "$RD_WORK/$1.png" -crop 4x452+413+96 +repage txt:- 2>/dev/null | awk '
    match($0, /srgba?\([0-9]+,[0-9]+,[0-9]+/) {
      s = substr($0, RSTART, RLENGTH); sub(/srgba?\(/, "", s); split(s, c, ",")
      if (c[1] >= 180 && c[2] >= 70 && c[2] <= 125 && c[3] >= 85 && c[3] <= 140) n++
    }
    END { print n + 0 }'
}
# Pixels that differ between two frames above the footer.
body_diff() {
  magick "$RD_WORK/$1.png" -crop 1280x778+0+0 +repage "$RD_WORK/$1-body.png"
  magick "$RD_WORK/$2.png" -crop 1280x778+0+0 +repage "$RD_WORK/$2-body.png"
  magick compare -metric AE "$RD_WORK/$1-body.png" "$RD_WORK/$2-body.png" null: 2>&1 | awk '{print int($1)}'
}
type_keys() { for k in "$@"; do rd_key "$k"; done; }
source_of() { rd_sql "SELECT source FROM shaders WHERE name = '$1'"; }

rd_start
rd_assert_hold_margin
rd_control_idle
# In the bind panel with grain selected, Down moves the highlight and the
# control's own Up puts it back before E.
rd_control_input

rd_check_eq "the seed fired: grain is in the file" "#version 330" "$(source_of grain | head -1)"
rd_shot b0

# --- 1: E, typing, Ctrl+Enter, the wheel, Ctrl+S, Escape ---------------
rd_key e
rd_shot e0
rd_check_eq "E opened the editor (the frame changed)" "changed" "$([ "$(body_diff b0 e0)" -gt 1000 ] && echo changed || echo same)"
rd_check_eq "no line is marked before a compile" "0" "$(ticks e0)"
type_keys o o p s space
rd_chord ctrl Return
rd_shot e1
rd_check_eq "Ctrl+Enter compiled and marked line 1 (one tick)" "60" "$(ticks e1)"
for _ in 1 2 3; do rd_click 800 300 5; done
for _ in 1 2 3; do rd_click 800 640 5; done
rd_chord ctrl s
rd_sql_until "SELECT substr(source, 1, 5) FROM shaders WHERE name = 'grain'" "oops " 5
rd_check_eq "Ctrl+S wrote what was typed ahead of #version" "oops #version 330" "$(source_of grain | head -1)"
rd_key Escape
rd_shot b1
rd_check_eq "Escape closed the editor, and nothing behind it scrolled" "0" "$(body_diff b0 b1)"

# --- 2: + new shader, its name field, Tab, Ctrl+S -----------------------
type_keys Down Down Down
rd_key e
rd_click 500 70
type_keys i n k
rd_key Tab
rd_key x
rd_chord ctrl s
rd_sql_until "SELECT count(*) FROM shaders WHERE name = 'ink'" "1" 5
rd_check_eq "the name typed in the field named the new shader" "1" "$(rd_sql "SELECT count(*) FROM shaders WHERE name = 'ink'")"
rd_check_eq "after Tab, x went to the source, not the name" "x#version 330" "$(source_of ink | head -1)"
rd_check_eq "and no shader took the starter name" "0" "$(rd_sql "SELECT count(*) FROM shaders WHERE name = 'shader-1'")"

rm -rf "$cfg"
exit "$RD_RC"

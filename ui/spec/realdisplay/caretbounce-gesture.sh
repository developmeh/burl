#!/usr/bin/env bash
# realdisplay: case
# BUG CARETBOUNCE (plan 285, note 1496; Paul, 2026-11-18: "the caret is
# also rather bouncy between nav and src when there are a lot of elements
# that change"; measured in note 1523). Real keys in the editor, and a real
# second writer on the file (`rd_sql_write`) putting lines ABOVE the caret
# while you type. The next key must land on the line you were typing on,
# and that line must stay at the same height on screen.
#
# Two outside writes, because the app takes two paths: one after your keys
# are saved (the buffer is reloaded: `#reload_body_preserving_caret!`, C2
# and C3), and one while a key is still unsaved (the buffer is flushed and
# merged instead). The line's text is read off the file; the painted y and
# the line under the caret off `BURL_UI_CARET_TRACE`, one line per frame.
#
# The world: 'Getting started' as 60 one-row list items, `- Line N.`, ids
# 00000000000000000000000000dd00NN; Ctrl+G's `:40`, then the editor.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
trace=$cfg/trace.jsonl
seed() {
  echo "DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  echo "DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')"
  local i=0 n
  for n in $(seq 1 60); do
    i=$((i + 1)); [ $((i % 10)) -eq 0 ] && i=$((i + 1))
    printf "INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b%03d', '- Line %d.', '00000000000000000000000000dd%04d')\n" $i $n $n
  done
  echo "UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'"
}
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(seed)"; export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all,down,find,type::40,find-open,edit-body"
export BURL_UI_CARET_TRACE=$trace
export RD_WINDOW=1280x800
LINE40=00000000000000000000000000dd0040

line40() { rd_sql "SELECT text FROM blocks WHERE stable_id = '$LINE40'"; }
# The last traced frame's field, read without jq (not in this shell).
traced() { tail -1 "$trace" | sed -n "s/.*\"$1\":\"\{0,1\}\([^\",}]*\).*/\1/p"; }
# Ten rows inserted after line 2 by the second writer, ids ee<tag>NN.
write_above() { # tag
  local vals="" k
  for k in $(seq 1 10); do
    vals="$vals,((SELECT id FROM notes WHERE title = 'Getting started'), 'b002$1$k', '- Written by another writer $1$k.', '000000000000000000000000ee$1$(printf %04d $k)')"
  done
  rd_sql_write "INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ${vals#,}"
}
# Waits until the trace reports `n` lines in the buffer, or 10 s.
wait_lines() { # n
  local _
  for _ in $(seq 1 100); do [ "$(traced lines)" = "$1" ] && return 0; sleep 0.1; done
  return 1
}

rd_start
rd_assert_hold_margin
rd_control_idle
rd_sql_write "SELECT 1" # the writer, started at top level (lib.sh)
rd_check_eq "the seed fired: line 40 is stored" "- Line 40." "$(line40)"
rd_check_eq "the caret starts on line 40, in the editor" "$LINE40 EditBody" "$(traced src_line_id) $(traced mode)"

# 1. Saved keys, then a write above.
rd_key Z
rd_sql_until "SELECT text FROM blocks WHERE stable_id = '$LINE40'" "Z- Line 40." 10
y_before=$(traced src_y)
write_above 11
wait_lines 70
rd_check_eq "the app adopted the outside write (70 lines)" 70 "$(traced lines)"
rd_check_eq "the caret is still on line 40" "$LINE40" "$(traced src_line_id)"
rd_check_eq "and line 40 is still at the same height ($y_before)" "$y_before" "$(traced src_y)"
rd_key Y
rd_sql_until "SELECT text FROM blocks WHERE stable_id = '$LINE40'" "ZY- Line 40." 10
rd_check_eq "the next key lands on line 40" "ZY- Line 40." "$(line40)"

# 2. An unsaved key, then a write above.
rd_key X
y_before=$(traced src_y)
write_above 22
wait_lines 80
rd_check_eq "the app adopted the second write (80 lines)" 80 "$(traced lines)"
rd_check_eq "the caret is still on line 40" "$LINE40" "$(traced src_line_id)"
rd_check_eq "and line 40 is still at the same height ($y_before)" "$y_before" "$(traced src_y)"
rd_key W
rd_sql_until "SELECT text FROM blocks WHERE stable_id = '$LINE40'" "ZYXW- Line 40." 10
rd_check_eq "the next key lands on line 40, after the unsaved one" "ZYXW- Line 40." "$(line40)"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

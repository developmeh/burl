#!/usr/bin/env bash
# realdisplay: case
# Plan 285, N3, from the editor (burl-support2's F1 on 346a3e13: the preview is
# always opened from the file browser, so recording the view at the preview
# lost the editor). As applykeep-gesture.sh, but the caret is the editor's:
# Ctrl+G :30, Enter into the editor, then Import a copy; a real click on
# Apply must land back IN THE EDITOR with its caret on line 30 at the same y.
#
# The original case's header follows.
#
# Plan 285, N3 (note 1523; burl-coordinator 2026-11-18: "Apply after a merge
# throws away where you were"), with a real pointer on the merge preview's
# Apply button. The script makes a drain: 'Getting started' as 60 one-row
# lines; Save As makes a copy, which gets ten lines above line 30; the
# original is opened again, the reading caret put on line 30 (Ctrl+G :30),
# and the copy imported, which opens the preview. Then a real click on
# Apply. Afterwards, off BURL_UI_CARET_TRACE: the same note is open, the
# reading caret is on line 30 by its id, and line 30 is painted at the same
# y as before Apply; off the file: the drain arrived (70 lines).
#
# Geometry, read off a 1280x800 render of this exact script on master
# cf3ac9c4: the preview's Apply button is x 430-634, y 483-508.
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
ins=""
for k in $(seq 1 10); do ins="$ins,remote-insert:2:- From the copy $k."; done
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(seed)"; export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all,down,save-as,browse-confirm,expand-all,down${ins},open-database,browse-down,browse-down,browse-open,expand-all,down,find,type::30,find-open,read-edit,frame:3,import-copy,browse-down,browse-open"
export BURL_UI_CARET_TRACE=$trace
export RD_WINDOW=1280x800
LINE30=00000000000000000000000000dd0030
APPLY_X=530; APPLY_Y=495

traced() { tail -1 "$trace" | sed -n "s/.*\"$1\":\"\{0,1\}\([^\",}]*\).*/\1/p"; }
gs_lines() { rd_sql "SELECT count(*) FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')"; }

rd_start
rd_assert_hold_margin
rd_control_idle
gs_id=$(rd_sql "SELECT id FROM notes WHERE title = 'Getting started'")
rd_check_eq "the preview is open (the fixture fired)" "MergePreview" "$(traced mode)"
rd_check_eq "the editor's caret is on line 30 of Getting started before Apply" "$gs_id $LINE30" "$(traced note) $(traced src_line_id)"
rd_check_eq "the drain has not arrived yet (60 lines)" 60 "$(gs_lines)"
# The editor's caret is not painted under the preview, so its height is
# read off the last frame drawn in the editor (frames 1-3, before the
# scripted Import).
y_before=$(grep '"mode":"EditBody"' "$trace" | tail -1 | sed -n 's/.*"src_y":\([0-9]*\).*/\1/p')
rd_check_eq "the editor painted line 30 before Import (the fixture fired)" yes "$([ -n "$y_before" ] && echo yes || echo no)"

rd_click $APPLY_X $APPLY_Y
sleep 1
rd_check_eq "the drain arrived (70 lines in the file)" 70 "$(gs_lines)"
rd_check_eq "Apply put you back in the editor" "EditBody" "$(traced mode)"
rd_check_eq "the same note is open" "$gs_id" "$(traced note)"
rd_check_eq "the editor's caret is on line 30" "$LINE30" "$(traced src_line_id)"
rd_check_eq "line 30 is painted at the same height ($y_before)" "$y_before" "$(traced src_y)"

# After Apply the editor has the keys, so a Down would move its caret, not
# the tree, and the input control below reads a tree move. Escape gives the
# tree the keys first.
rd_key Escape
rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"

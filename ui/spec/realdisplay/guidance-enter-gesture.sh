#!/usr/bin/env bash
# realdisplay: case
# After a real Enter at the end of the guidance buffer, the caret is drawn
# at column 0 of the new line, and the next real key lands there (plan
# 285, BUG GUIDECARET). Run it with `just realdisplay`.
#
# Each arm launches a fresh window on the demo notebook, opens note 1's
# guidance box and replaces its text with BURL_UI_SCRIPT, then presses
# real keys, which reach raylib's keyboard as a script's `newline` never
# does. It quits with Ctrl+Q and reads the manifest burl writes on the way
# out: `guidance_edit`, `guidance_scroll` and `guidance_carets`.
#
# Two readings of the caret, because master's manifest has no
# `guidance_carets`: the manifest's, and the caret's pixels. The caret is
# a 2 px column of the marker colour; `caret_y` finds its top edge in a
# capture taken before the quit, and the row is (y - box top) / 22.
#
# Measured on master 22344b7d (2026-10-30), before `#guidance_wrap`
# walked the editor's lines:
#
#     Return after "Keep it short."   caret pixels on row 0, box 0 1 1
#     Return after 18 rules           caret pixels on row 0, box 0 18 10
#
# The hold, the key typed after Return, and Return before the text were
# right on both builds. They are the controls: a dead keyboard would
# leave the caret where the hold has it.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
res=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

OPEN=expand-all,down,toggle-guidance-box,click:486:70,select-all
SHORT="$OPEN,clipboard:Keep it short.,paste"
RULES='- Rule 1: name the ticket.\n- Rule 2: quote the source.\n- Rule 3: measure then claim.\n- Rule 4: one change a commit.\n- Rule 5: keep examples runnable.\n- Rule 6: prefer the shortest one.\n- Rule 7: read the verdict off a file.\n- Rule 8: kill by pid.\n- Rule 9: rules before goldens.\n- Rule 10: predict the movers.\n- Rule 11: a green suite is not proof.\n- Rule 12: mutate the source.\n- Rule 13: label every number.\n- Rule 14: date every record.\n- Rule 15: clean up after yourself.\n- Rule 16: ask before pushing a tag.\n- Rule 17: say what was left undone.\n- Rule 18: stop at the AC.'
LONG="expand-all,down,toggle-guidance-box,edit-guidance,select-all,clipboard:$RULES,paste"

# The marker colour's pixels inside the guidance box's text column, as
# "y count" for the topmost row that holds any. The caret is the only
# thing drawn in that colour there on these notes.
caret_y() { # capture, x0, x1, y0, y1
  magick "$res/$1.png" -crop "$(($3 - $2))x$(($5 - $4))+$2+$4" +repage txt:- 2>/dev/null \
    | awk -v want="$MARKER" -v y0="$4" '
      /^#/ { next }
      { split($1, p, /[,:]/); if (index($0, want)) { n++; if (top == "" || p[2] < top) top = p[2] } }
      END { if (n) print top + y0, n; else print "none 0" }'
}

# Launches, runs the gesture named by $2, captures, quits, and leaves
# the manifest, flattened onto one line, in $res/$1.json.
arm() { # name, gesture, BURL_UI_SCRIPT setup, [window]
  export BURL_UI_MANIFEST="$res/$1.raw.json" BURL_UI_SCRIPT="$3"
  RD_WINDOW="${4:-800x450}"
  rd_start
  "$2"
  rd_shot "$1"
  cp "$RD_WORK/$1.png" "$res/$1.png"
  rd_chord ctrl q 2>/dev/null
  local deadline=$((SECONDS + 10))
  while [ -e "/proc/$RD_APP_PID" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
  [ -e "/proc/$RD_APP_PID" ] && rd_die "$1: still running 10s after Ctrl+Q, so no manifest was written"
  [ -s "$res/$1.raw.json" ] || rd_die "$1: no manifest written -- every field below would read as empty"
  sed 's/^ *//' "$res/$1.raw.json" | tr -d '\n' >"$res/$1.json"
  RD_APP_PID=""
  rd_cleanup
}

field() { grep -o "\"$2\": \"[^\"]*\"" "$res/$1.json" | head -1 | cut -d'"' -f4; }
carets() { grep -o '"guidance_carets": \[[][0-9,]*\]' "$res/$1.json" | sed 's/.*: //'; }
gscroll() { grep -o '"guidance_scroll": {[^}]*}' "$res/$1.json" | grep -o '[0-9][0-9]*' | tr '\n' ' ' | sed 's/ $//'; }

g_hold()  { sleep 3; }
g_enter() { rd_key Return; }
g_type()  { rd_key Return; rd_key x; }
g_home()  { rd_key Home; rd_key Return; }

# The caret colour in the default theme, and the y of the box's first
# row's caret top at both window sizes (read off master's frames,
# 2026-10-30). Rows are ROW_HEIGHT, 22 px, apart.
MARKER='#0052AC'
ROW0_Y=31
pixel_row() { # capture, x1
  local top n
  read -r top n < <(caret_y "$1" 416 "$2" 30 400)
  [ "$top" = none ] && { echo none; return; }
  echo $(( (top - ROW0_Y) / 22 ))
}

arm hold g_hold "$SHORT"
arm enter g_enter "$SHORT"
arm typed g_type "$SHORT"
arm home g_home "$SHORT"
arm long g_enter "$LONG" 1280x800

echo
echo "guidance_carets is [row,col], rows from the top of the block; the"
echo "pixel row is the caret's row on screen, counted from the box's first row."
rd_check_eq "hold: the text is untouched"            'Keep it short.' "$(field hold guidance_edit)"
rd_check_eq "hold: the caret is at the end of row 0" '[[0,14]]' "$(carets hold)"
rd_check_eq "hold: caret pixels on row"              0 "$(pixel_row hold 560)"
rd_check_eq "enter: a newline at the end"            'Keep it short.\n' "$(field enter guidance_edit)"
rd_check_eq "enter: the box has two rows"            '0 2 2' "$(gscroll enter)"
rd_check_eq "enter: the caret is at 1:0"             '[[1,0]]' "$(carets enter)"
rd_check_eq "enter: caret pixels on row"             1 "$(pixel_row enter 560)"
rd_check_eq "typed: the key lands on the new line"   'Keep it short.\nx' "$(field typed guidance_edit)"
rd_check_eq "typed: the caret is at 1:1"             '[[1,1]]' "$(carets typed)"
rd_check_eq "typed: caret pixels on row"             1 "$(pixel_row typed 560)"
rd_check_eq "home: Enter before the text"            '\nKeep it short.' "$(field home guidance_edit)"
rd_check_eq "home: the caret is at 1:0"              '[[1,0]]' "$(carets home)"
rd_check_eq "home: caret pixels on row"              1 "$(pixel_row home 560)"
rd_check_eq "long: the box follows to the new row"   '9 19 10' "$(gscroll long)"
rd_check_eq "long: the caret is at 18:0"             '[[18,0]]' "$(carets long)"
rd_check_eq "long: caret pixels on the last row"     9 "$(pixel_row long 1040)"
echo "manifests and captures: $res"
exit "$RD_RC"

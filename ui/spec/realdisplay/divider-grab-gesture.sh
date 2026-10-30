#!/usr/bin/env bash
# realdisplay: case
# A text selection dragged across a pane divider keeps selecting, and the
# divider stays put (plan 285, DIVIDERGRAB). Run it with `just realdisplay`.
#
# Each arm launches a fresh window at 800x450, makes one held drag, quits
# with Ctrl+Q, and reads the manifest burl writes on the way out: the
# "tree" and "context" region widths, and the selection. At that size the
# tree divider is at x=380 and the CONTEXT edge at x=580, and the body's
# only line, "Start here.", runs from about x=416 to x=493 at y=18.
#
# Measured on master 19552c85 (2026-10-30), before `Splitter#update`
# started a drag only on the frame the button goes down:
#
#     body press, swept to x=340 and back     tree 380 -> 430
#     body press, swept to x=620 and back     context 221 -> 331
#
# and the same in the editor. The two presses ON a divider are the input
# controls: a dead pointer would leave every width unchanged too, which
# is the passing answer for the four body arms.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
res=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

TREE_W=380
CONTEXT_W=221
Y=18

X() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" "$@"; }

# Moves the held pointer from x=$1 to x=$2 along row $3, 3 px a step and
# about two frames a step, so every divider's 4 px grab band gets at
# least one frame with the pointer inside it.
sweep() { # from, to, y
  local x=$1 step=3
  [ "$1" -gt "$2" ] && step=-3
  while { [ "$step" -gt 0 ] && [ "$x" -le "$2" ]; } || { [ "$step" -lt 0 ] && [ "$x" -ge "$2" ]; }; do
    X mousemove --window "$RD_WIN" "$x" "$3"
    sleep 0.03
    x=$((x + step))
  done
}

# One held drag: press at the first x, sweep through the rest, release.
drag() { # y, x0, x1, x2...
  local y=$1 from=$2; shift 2
  X mousemove --sync --window "$RD_WIN" "$from" "$y"; sleep 0.1
  X mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"
  for to in "$@"; do sweep "$from" "$to" "$y"; sleep 0.15; from=$to; done
  X mouseup --window "$RD_WIN" 1; sleep 0.5
}

# Launches, runs the gesture named by $2, quits, and leaves the
# manifest, flattened onto one line, in $res/$1.json.
arm() { # name, gesture, [BURL_UI_SCRIPT setup]
  export BURL_UI_MANIFEST="$res/$1.raw.json"
  if [ -n "${3:-}" ]; then export BURL_UI_SCRIPT="$3"; else unset BURL_UI_SCRIPT; fi
  rd_start
  "$2"
  rd_chord ctrl q 2>/dev/null
  local deadline=$((SECONDS + 10))
  while [ -e "/proc/$RD_APP_PID" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
  [ -e "/proc/$RD_APP_PID" ] && rd_die "$1: still running 10s after Ctrl+Q, so no manifest was written"
  [ -s "$res/$1.raw.json" ] || rd_die "$1: no manifest written -- every width below would read as empty"
  sed 's/^ *//' "$res/$1.raw.json" | tr -d '\n' >"$res/$1.json"
  # The app has exited, so its pid is free for the system to reuse;
  # cleanup must not kill whatever holds it now.
  RD_APP_PID=""
  rd_cleanup
}

width() { # arm, region
  grep -o "\"name\": \"$2\",\"bbox\": \[[-0-9.]*,[-0-9.]*,[-0-9.]*" "$res/$1.json" | awk -F, '{print $NF}'
}
read_selection() { grep -o '"read_selection_text": "[^"]*"' "$res/$1.json" | cut -d'"' -f4; }
body_bands() { grep -o '"body_selection": \[[][0-9.,]*\]' "$res/$1.json" | grep -o '\[[0-9.]*,' | wc -l; }

g_hold()     { sleep 3; }
g_on_tree()  { drag 200 380 330; }
g_on_ctx()   { drag 300 580 520; }
g_to_tree()  { drag "$Y" 490 340 430; }
g_to_ctx()   { drag "$Y" 420 620 470; }
# Pressed in the body while decorating, so the press is a pick and the
# dividers are not driven. The pick opens the bind panel, and one Esc
# closes it. The held pointer then moves onto the tree divider, and a
# second Esc leaves decorate mode there. So the first frame that drives
# the dividers again finds the button already down over one, which a
# press edge remembered from an earlier frame would read as a new press.
g_decorate() {
  X mousemove --sync --window "$RD_WIN" 490 "$Y"; sleep 0.1
  X mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"
  rd_key Escape
  sweep 490 380 "$Y"; sleep 0.15
  rd_key Escape
  sweep 380 340 "$Y"; sleep 0.15; sweep 340 430 "$Y"; sleep 0.15
  X mouseup --window "$RD_WIN" 1; sleep 0.5
}
# The Serve panel spans x 180..620 at 800x450, over both dividers. Its
# address field is at y 190..214, so these press inside the field at each
# divider's x and move while held.
g_serve_tree() { drag 202 380 330; }
g_serve_ctx()  { drag 202 580 520; }

arm hold g_hold
arm on-tree g_on_tree
arm on-ctx g_on_ctx
arm read-tree g_to_tree
arm read-ctx g_to_ctx
arm edit-tree g_to_tree edit-body
arm edit-ctx g_to_ctx edit-body
arm decorate-tree g_decorate decorate
arm serve-tree g_serve_tree serve
arm serve-ctx g_serve_ctx serve

echo
echo "controls:"
rd_check_eq "no input: the tree keeps its width" "$TREE_W" "$(width hold tree)"
rd_check_eq "no input: CONTEXT keeps its width" "$CONTEXT_W" "$(width hold context)"
w=$(width on-tree tree)
rd_check_eq "a press on the tree divider resizes the tree" moved "$([ -n "$w" ] && [ "$w" != "$TREE_W" ] && echo moved || echo "unchanged ($w)")"
w=$(width on-ctx context)
rd_check_eq "a press on the CONTEXT edge resizes CONTEXT" moved "$([ -n "$w" ] && [ "$w" != "$CONTEXT_W" ] && echo moved || echo "unchanged ($w)")"

echo "a selection dragged across a divider and back:"
for a in read-tree read-ctx edit-tree edit-ctx; do
  rd_check_eq "$a: the tree keeps its width" "$TREE_W" "$(width "$a" tree)"
  rd_check_eq "$a: CONTEXT keeps its width" "$CONTEXT_W" "$(width "$a" context)"
done
mode=$(grep -o '"mode": "[A-Za-z]*"' "$res/decorate-tree.json" | head -1 | cut -d'"' -f4)
rd_check_eq "decorate-tree: Esc left decorate mode while the button was held" Tree "$mode"
rd_check_eq "decorate-tree: the tree keeps its width" "$TREE_W" "$(width decorate-tree tree)"
echo "a press inside a panel that lies over a divider:"
for a in serve-tree serve-ctx; do
  mode=$(grep -o '"mode": "[A-Za-z]*"' "$res/$a.json" | head -1 | cut -d'"' -f4)
  rd_check_eq "$a: the Serve panel was still open" Serve "$mode"
  rd_check_eq "$a: the tree keeps its width" "$TREE_W" "$(width "$a" tree)"
  rd_check_eq "$a: CONTEXT keeps its width" "$CONTEXT_W" "$(width "$a" context)"
done
for a in read-tree read-ctx; do
  s=$(read_selection "$a")
  rd_check_eq "$a: the reading selection is not empty ('$s')" yes "$([ -n "$s" ] && echo yes || echo no)"
done
for a in edit-tree edit-ctx; do
  rd_check_eq "$a: the editor draws a selection band" yes "$([ "$(body_bands "$a")" -gt 0 ] && echo yes || echo no)"
done

rm -rf "$cfg" "$res"
exit "$RD_RC"

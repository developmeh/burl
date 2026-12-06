#!/usr/bin/env bash
# realdisplay: case
# The first-draw mark (plan 411, REVIEW 2247 item 4 A; the coordinator's
# addition on approval): burl is killed while drawing a shader for the
# first time, and the next open keeps that shader off and says so. Run it
# with `just realdisplay`.
#
# ## Why this needs a real display
#
# The mark is only worth anything if it is on disk while a draw is stuck,
# which no scenario can arrange: the render harness never hangs and never
# dies. Here a real GL context (Xvfb's software GL, so the stall is CPU
# time and nothing else's GPU) runs a fragment shader that takes minutes a
# pixel, the person presses Enable shaders, and burl is killed with
# SIGKILL while that frame is stuck.
#
# ## What is asserted, and how it is read
#
# - From the MARK FILE (`$BURL_UI_SHADER_TRUST.drawing`): absent before
#   the press, even after a second with no input (the absence control);
#   present and naming `fire` while the draw is stuck, and still there
#   after the kill; gone once the next burl has read it.
# - From the TRUST STORE: `fire`'s hash stopped in this file after the
#   reopen.
# - From the MANIFEST the reopened burl writes on Ctrl+Q: `fire` stopped
#   and the strip's sentence naming it; from the PIXELS, the strip up.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg="$(mktemp -d)"
res="$(mktemp -d)"
export HOME="$cfg" XDG_CONFIG_HOME="$cfg/.config"
export BURL_UI_SETTINGS="$cfg/settings.json" BURL_UI_SHADER_TRUST="$cfg/trust.json"
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo
unset SSH_AUTH_SOCK
export RD_WINDOW=1280x800 RD_HOLD=0.25 RD_DB_AT="$res/notes.burl"
mark="$cfg/trust.json.drawing"

STRIP_Y=766
# Column 1, left of the text: at x 10 the first glyph of the sentence
# reads srgb(244,194,0), which is neither gold nor not-gold.
STRIP_X=1
GOLD='srgb(255,203,0)'
pixel() { magick "$RD_WORK/$1.png" -format "%[pixel:p{$2,$3}]" info: 2>/dev/null; }
enable_x() {
  magick "$RD_WORK/$1.png" -crop "640x1+640+$STRIP_Y" +repage txt:- 2>/dev/null \
    | awk '/^#/ { next } / #F5F5F5 / { split($1, p, /[,:]/); print p[1] + 640; exit }'
}

# A fire that never finishes a frame in any time this case waits: two
# billion iterations a fragment, each one's result kept, so no compiler
# can drop the loop.
SLOW='#version 330
in vec2 fragTexCoord;
out vec4 finalColor;
void main() {
  float x = 0.0;
  for (int i = 0; i < 2000000000; i++) { x += sin(float(i) * fragTexCoord.x); }
  finalColor = vec4(fract(x), 0.2, 0.0, 1.0);
}'

# --- First open: fire placed on a note, nothing allowed ---------------
export BURL_UI_SCRIPT='stamp-stickers,shader-feature-untrusted,expand-all,down,down,down,frame:2,stamp-place:fire:176:40:perpetual:4'
rd_start
# The stranger's fire, swapped for the slow one from outside, as a peer's
# write would arrive; it waits like the rest.
rd_sql_write "UPDATE shaders SET source = '$SLOW' WHERE name = 'fire'"
sleep 2
rd_shot before
[ "$(pixel before $STRIP_X $STRIP_Y)" = "$GOLD" ] || rd_die "the strip is not up before the press"
sleep 1
[ -e "$mark" ] && rd_die "a first-draw mark exists before anything was allowed to draw"
rd_note "the strip is up and there is no mark (absence control)"

x="$(enable_x before)"
[ -n "$x" ] || rd_die "no Enable shaders button found on the strip's row"
rd_click $((x + 12)) "$STRIP_Y"
deadline=$((SECONDS + 20))
while [ ! -e "$mark" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
[ -e "$mark" ] || rd_die "no first-draw mark 20s after Enable shaders"
grep -q '"name":"fire"' "$mark" || rd_die "the mark does not name fire: $(cat "$mark")"
sleep 3
[ -e "$mark" ] || rd_die "the mark was cleared, so the slow frame finished: this case did not stall a draw"
kill -KILL "$RD_APP_PID"
deadline=$((SECONDS + 10))
while [ -e "/proc/$RD_APP_PID" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
[ -e "/proc/$RD_APP_PID" ] && rd_die "burl survived SIGKILL"
RD_APP_PID=""
[ -e "$mark" ] || rd_die "the mark is gone after the kill"
rd_note "killed during fire's first draw; the mark names it"
rd_cleanup

# --- Reopen: fire stays off, and the strip says why --------------------
unset BURL_UI_SCRIPT
export BURL_UI_MANIFEST="$res/second.raw.json"
rd_start
rd_shot reopened
[ "$(pixel reopened $STRIP_X $STRIP_Y)" = "$GOLD" ] || rd_die "no strip on the reopen"
[ -e "$mark" ] && rd_die "the reopened burl left the mark in place"
fire_hash="$(printf '%s' "$SLOW" | sha256sum | cut -c1-64)"
grep -q "\"stopped\":{[^}]*$fire_hash" "$cfg/trust.json" || rd_die "fire's hash is not stopped in the store: $(cat "$cfg/trust.json")"
cp "$RD_WORK"/*.png "${RD_KEEP:-/dev/null}"/ 2>/dev/null
rd_chord ctrl q 2>/dev/null
deadline=$((SECONDS + 10))
while [ -e "/proc/$RD_APP_PID" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
[ -s "$res/second.raw.json" ] || rd_die "no manifest written on the reopen"
flat="$(sed 's/^ *//' "$res/second.raw.json" | tr -d '\n')"
case "$flat" in
  *'"fire": "stopped"'*) ;;
  *) rd_die "fire is not stopped in the reopened manifest: $(grep -o '"states": {[^}]*}' <<<"$flat")" ;;
esac
case "$flat" in
  *'burl closed while drawing \"fire\"'*) ;;
  *) rd_die "the strip does not name fire: $(grep -o '"offer_message": "[^"]*' <<<"$flat")" ;;
esac
RD_APP_PID=""
rd_note "reopened: fire stopped, the strip names it"

echo "PASS shader-crash-mark-gesture"

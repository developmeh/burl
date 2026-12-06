#!/usr/bin/env bash
# realdisplay: case
# Enable shaders, pressed with a real pointer, survives closing and
# reopening the file (plan 411, REVIEW 2247, SHADER-TRUST; the
# coordinator's addition on approval). Run it with `just realdisplay`.
#
# ## Why this needs a real display
#
# Every SHADER-TRUST scenario dispatches `trust-shaders` straight into
# `App#build_actions`. None proves that a press on the strip's Enable
# shaders reaches it through raylib's input and the strip's own hit test
# (`#shader_offer_button_at`), or that what it records is read back by a
# second burl opening the same file, which no single-process scenario can
# show.
#
# ## What is asserted, and how it is read
#
# - From the TRUST STORE (`$BURL_UI_SHADER_TRUST`): nothing before the
#   press, even after a second with no input (the absence control); after
#   it, this file's four stickers allowed, one hash each.
# - From the PIXELS: the gold strip is up before the press and gone after
#   it, and stays gone when the file is opened again.
# - From the MANIFEST each run writes on Ctrl+Q: every shader `allowed`
#   and no strip, after the press and again after the reopen.
#
# The file is a stranger's: burl's four stickers installed by nobody
# (`stamp-stickers`), so nothing signs them and the strip asks.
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

# The strip at 1280x800: 28 px above the 20 px footer, so its buttons'
# middle row is y 766. Gold is raylib's GOLD; the buttons are RAYWHITE.
STRIP_Y=766
# Column 1, left of the text: at x 10 the first glyph of the sentence
# reads srgb(244,194,0), which is neither gold nor not-gold.
STRIP_X=1
GOLD='srgb(255,203,0)'
pixel() { magick "$RD_WORK/$1.png" -format "%[pixel:p{$2,$3}]" info: 2>/dev/null; }
# The first RAYWHITE pixel on the strip's middle row, right half: Enable
# shaders' left edge, since "Not now" is the rightmost button.
enable_x() {
  magick "$RD_WORK/$1.png" -crop "640x1+640+$STRIP_Y" +repage txt:- 2>/dev/null \
    | awk '/^#/ { next } / #F5F5F5 / { split($1, p, /[,:]/); print p[1] + 640; exit }'
}
allowed_count() { [ -f "$cfg/trust.json" ] || { echo 0; return; }; grep -o '"allowed":{[^}]*}' "$cfg/trust.json" | grep -o '[0-9a-f]\{64\}' | sort -u | wc -l; }

quit() { # name
  rd_chord ctrl q 2>/dev/null
  local deadline=$((SECONDS + 10))
  while [ -e "/proc/$RD_APP_PID" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.25; done
  [ -e "/proc/$RD_APP_PID" ] && rd_die "$1: still running 10s after Ctrl+Q, so no manifest was written"
  [ -s "$res/$1.raw.json" ] || rd_die "$1: no manifest written -- every field below would read as empty"
  sed 's/^ *//' "$res/$1.raw.json" | tr -d '\n' >"$res/$1.json"
  RD_APP_PID=""
  rd_cleanup
}
states() { grep -o '"states": {[^}]*}' "$res/$1.json" | sed 's/"states": //'; }
offer_up() { grep -o '"offer_visible": [a-z]*' "$res/$1.json" | head -1 | awk '{print $2}'; }

# --- First open: a stranger's stickers, the strip up ------------------
export BURL_UI_MANIFEST="$res/first.raw.json" BURL_UI_SCRIPT='stamp-stickers,shader-feature-untrusted'
rd_start
rd_shot before
[ "$(pixel before $STRIP_X $STRIP_Y)" = "$GOLD" ] || rd_die "the strip is not up before the press (read $(pixel before $STRIP_X $STRIP_Y) at $STRIP_X,$STRIP_Y)"
sleep 1
rd_shot idle
[ "$(allowed_count)" = "0" ] || rd_die "a second with no input allowed $(allowed_count) shader(s)"
rd_note "the strip is up and nothing is allowed (absence control)"

x="$(enable_x before)"
[ -n "$x" ] || rd_die "no Enable shaders button found on the strip's row"
rd_click $((x + 12)) "$STRIP_Y"
rd_shot after
[ "$(pixel after $STRIP_X $STRIP_Y)" != "$GOLD" ] || rd_die "the strip is still up after Enable shaders"
[ "$(allowed_count)" = "4" ] || rd_die "Enable shaders allowed $(allowed_count) shader(s), expected the four stickers"
rd_note "Enable shaders closed the strip and allowed 4 shaders by hash"
cp "$RD_WORK"/*.png "${RD_KEEP:-/dev/null}"/ 2>/dev/null
quit first
[ "$(offer_up first)" = "false" ] || rd_die "first run's manifest says the strip is up"
case "$(states first)" in
  *waiting*|*off*|*stopped*) rd_die "first run's shaders after Enable: $(states first)" ;;
esac

# --- Reopen: the same file, nothing scripted --------------------------
unset BURL_UI_SCRIPT
export BURL_UI_MANIFEST="$res/second.raw.json"
rd_start
rd_shot reopened
[ "$(pixel reopened $STRIP_X $STRIP_Y)" != "$GOLD" ] || rd_die "the strip came back when the file was opened again"
cp "$RD_WORK"/*.png "${RD_KEEP:-/dev/null}"/ 2>/dev/null
quit second
[ "$(offer_up second)" = "false" ] || rd_die "the reopened file's manifest says the strip is up"
want='{"bin-on-fire": "allowed","fire": "allowed","party": "allowed","wait": "allowed"}'
[ "$(states second)" = "$want" ] || rd_die "reopened, the shaders read $(states second), expected $want"
rd_note "reopened: every shader allowed and no strip"

echo "PASS shader-enable-persists-gesture"

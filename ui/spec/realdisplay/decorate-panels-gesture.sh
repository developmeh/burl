#!/usr/bin/env bash
# realdisplay: case
# Plan 186 slice 9b, AC 6: a panel Decorate mode froze cannot act.
#
# raygui is immediate-mode: its controls act as they are drawn, so a
# frozen panel whose update never runs could still start something from
# its draw. The frozen draw holds `Raygui.lock` for that reason
# (`App#draw_open_kit_panel`), and only real input can show it holds: a
# script's steps run before the first frame, and raygui never sees them.
#
# Two launches, one witness that is not a pixel: whether the app's own
# process holds a listening socket on the serve port, read off /proc.
#
#   1. Serve chosen from "panels >" and frozen. A real click on its Start
#      starts NOTHING: no listener. It picks instead (the bind panel opens,
#      F-e), and after Esc the frozen panel is back with Start unchanged.
#      Then the press a pick does not take: off the panel, dragged onto
#      Start, released there. raygui fires a button on any release over it,
#      so only the lock stops this one. Measured both ways: a build without
#      the lock starts serving here (a listener appears), the real one
#      does not.
#      A hover over the frozen panel changes the frame first, so the
#      click is known to reach the app.
#   2. CONTROL: Serve opened the ordinary way. The same click on the same
#      pixel starts serving: a listener appears, owned by the app.
#
# Usage: BURL_UI=$(nix build --no-link --print-out-paths .#burl-ui)/bin/burl-ui \
#          ui/spec/realdisplay/decorate-panels-gesture.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SEED_SQL="$(cat ../render/seed/transclusion-embed-kinds-a.sql)"
export RD_WINDOW=1280x800

# `Serve::Host::DEFAULT_PORT` (backend/src/burl/serve/host.cr), as hex the
# way /proc/net/tcp writes it.
PORT=7373
PORT_HEX=$(printf '%04X' "$PORT")
# The Start button, from `#draw_serve_panel` at 1280x800: the panel is
# 440 x 380 centred in 1280 x 780 (420,200), the button its first half
# above the bottom padding (430,542 205x28). Its centre:
START="532 556"
START_BOX="205 28 430 542"
PANEL_HOVER="640 300"
# The bind panel, from decorate-bind-panel's manifest at 1280x800 (panel.bind,
# its bounds grown by one): w h x y.
BIND_PANEL="362 226 419 249"
OFF_PANEL="1150 600"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s px (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s px (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s px (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s px (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; sleep 0.5; }

# Whether pid $1 holds a listening TCP socket on $PORT: its socket inodes
# against /proc/net/tcp's LISTEN (0A) rows for the port. Read off files.
listening() {
  local fds="$RD_WORK/fds.txt" rows="$RD_WORK/listen.txt"
  ls -l "/proc/$1/fd" 2>/dev/null | grep -o 'socket:\[[0-9]*\]' | tr -dc '0-9\n' >"$fds"
  awk -v p="$PORT_HEX" 'NR > 1 { split($2, a, ":"); if (a[2] == p && $4 == "0A") print $10 }' /proc/net/tcp /proc/net/tcp6 >"$rows"
  if [ -s "$rows" ] && grep -qxF -f "$rows" "$fds"; then echo yes; else echo no; fi
}

# Nothing else may hold the port, or the control could not tell whose
# listener it saw.
awk -v p="$PORT_HEX" 'NR > 1 { split($2, a, ":"); if (a[2] == p && $4 == "0A") print }' /proc/net/tcp /proc/net/tcp6 >"$cfg/busy.txt"
[ -s "$cfg/busy.txt" ] && rd_die "port $PORT is already listening on this machine -- the control could not be told apart from it"

RD_RC=0

# --- 1. frozen: Serve chosen from "panels >" ----------------------------
downs=""; for _ in $(seq 1 11); do downs="$downs,decorate-panels-down"; done
export BURL_UI_SCRIPT="expand-all,down,decorate,decorate-panels$downs,decorate-panels-choose"
rd_start
rd_assert_hold_margin
rd_control_idle
park $OFF_PANEL; rd_shot f0
park $PANEL_HOVER; rd_shot f1
more_than "CONTROL (input): hovering the frozen panel outlines it" 1000 "$(px "$(rd_diff f0 f1)")"
rd_check_eq "the frozen app holds no listener before the click" no "$(listening "$RD_APP_PID")"
rd_shot f2
# In Decorate mode a click is a pick: on the frozen panel it opens the bind
# panel (DM5) for panel.serve, and the panel is hidden under it (F-e, Paul
# 2026-10-14). What it must not do is reach the Start button.
rd_click $START; sleep 1; rd_shot f3
rd_check_eq "a click on the frozen Serve panel's Start starts nothing" no "$(listening "$RD_APP_PID")"
more_than "...it picks instead: the bind panel opens over the frame" 5000 "$(px "$(rd_diff_in f2 f3 $BIND_PANEL)")"
rd_key Escape; sleep 0.5; rd_shot f4
at_most "Esc brings the frozen panel back, Start unchanged" 0 "$(px "$(rd_diff_in f2 f4 $START_BOX)")"
rd_check_eq "...and still nothing is serving" no "$(listening "$RD_APP_PID")"
# The press a pick does not take: off the panel, where nothing is live to
# the pick, then dragged onto Start and released there. raygui fires a
# button on a release over it wherever the press began, so this reaches
# the button with no bind panel in the way. Only the lock stops it.
drag_release() { # x1 y1 x2 y2
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousedown --window "$RD_WIN" 1; sleep "$RD_HOLD"
  for k in 1 2 3 4 5; do
    DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" $(( $1 + ($3 - $1) * k / 5 )) $(( $2 + ($4 - $2) * k / 5 ))
    sleep 0.06
  done
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mouseup --window "$RD_WIN" 1; sleep 1
}
drag_release $OFF_PANEL $START; rd_shot f5
rd_check_eq "a press off the panel released on Start starts nothing" no "$(listening "$RD_APP_PID")"
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the click" yes "$alive"
if [ -n "${RD_KEEP:-}" ]; then mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/; fi
frozen_idle=$RD_IDLE_DELTA
rd_cleanup
trap - EXIT

# --- 2. CONTROL: Serve opened the ordinary way --------------------------
export BURL_UI_SCRIPT="expand-all,down,serve"
rd_start
rd_shot s0
rd_check_eq "CONTROL: the app holds no listener before the click" no "$(listening "$RD_APP_PID")"
rd_click $START; sleep 1; rd_shot s1
rd_check_eq "CONTROL: the same click on an open Serve panel starts serving" yes "$(listening "$RD_APP_PID")"
more_than "CONTROL: ...and the button changes (Start becomes Stop)" 20 "$(px "$(rd_diff_in s0 s1 $START_BOX)")"
if [ -n "${RD_KEEP:-}" ]; then mkdir -p "$RD_KEEP/control" && cp "$RD_WORK"/*.png "$RD_KEEP/control"/; fi

rm -rf "$cfg"
echo
echo "idle control was $frozen_idle px."
exit "$RD_RC"

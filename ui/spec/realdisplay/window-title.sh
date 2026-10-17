#!/usr/bin/env bash
# realdisplay: case
# The OS window title names the open note as `<number> <title>` (plan 285,
# BUG WINTITLE; Paul, 2026-10-17: "include the note number at the start").
# Run it with `just realdisplay`.
#
# `ui/spec/window_title_spec.cr` asserts `App#window_title`. This asserts
# that the window manager is given it, read back off the window as
# `_NET_WM_NAME` with `xprop`.
#
# Two launches. With no path, burl opens an empty in-memory session: no
# note is open, so the title is burl's own. That is the control the AC
# asks for, read before any note is opened, and a second read after an
# idle hold shows the title does not move on its own. Return then makes
# the first note, and typing names it. On the demo notebook the launch
# opens the first root note, Down switches to the next, and F2 renames
# it. Each title is compared with the note's id and title in the
# database, so the number is the note's and not a counter.
#
# Not driven here: going back to burl's own title on close. The File
# menu has no row for an empty session, and a dialog is out of reach of
# this harness, so that one is the spec's ("goes back to burl's own
# title when the notebook is closed").
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

command -v xprop >/dev/null || rd_die "xprop not on PATH"

# Text into the focused field, as key-repeat-gesture.sh types it.
rd_type() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" "$1"
  sleep 0.3
}

# The window's title, through a file (#233), with xprop's
# `_NET_WM_NAME(UTF8_STRING) = "..."` wrapper taken off.
title() {
  DISPLAY="$RD_DISP" xprop -id "$RD_WIN" _NET_WM_NAME >"$RD_WORK/title.txt" 2>&1
  sed -n 's/^_NET_WM_NAME(UTF8_STRING) = "\(.*\)"$/\1/p' "$RD_WORK/title.txt"
}

# Waits up to 5 s for the title to read $1, then prints what it reads.
title_until() {
  local t
  for _ in $(seq 1 50); do
    t="$(title)"
    [ "$t" = "$1" ] && break
    sleep 0.1
  done
  printf '%s' "$t"
}

# --- no path: an empty in-memory session ------------------------------
RD_NO_PATH=1 rd_start
rd_assert_hold_margin
rd_check_eq "before any note is opened, the title is burl's own" burl "$(title)"
sleep 2
rd_check_eq "and it stays so over an idle hold (control)" burl "$(title)"

rd_key Return
rd_type "Alpha"
rd_key Return
t="$(title)"
case "$t" in
  [0-9]*" Alpha") verdict=PASS ;;
  *) verdict=FAIL; RD_RC=1 ;;
esac
printf '  %-4s %-56s %s (want <number> Alpha)\n' "$verdict" "a note made and named is the title, number first" "$t"
rd_cleanup

# --- the demo notebook ------------------------------------------------
rd_start
rd_assert_hold_margin

roots="$(rd_sql "SELECT id || ' ' || title FROM notes WHERE parent_id IS NULL AND archived = 0 ORDER BY sort_key LIMIT 2")"
first="$(printf '%s\n' "$roots" | sed -n 1p)"
second="$(printf '%s\n' "$roots" | sed -n 2p)"
[ -n "$first" ] && [ -n "$second" ] || rd_die "the demo notebook has fewer than two root notes: [$roots]"

rd_check_eq "launch opens the first root note" "$first" "$(title_until "$first")"

rd_key Down
rd_check_eq "Down switches the title to the next note" "$second" "$(title_until "$second")"

id="${second%% *}"
rd_key F2
rd_type "Renamed here"
rd_key Return
rd_sql_until "SELECT title FROM notes WHERE id = $id;" "Renamed here" 20 >/dev/null \
  || rd_die "the rename never reached the database, so the title below cannot be judged"
rd_check_eq "a rename reaches the title" "$id Renamed here" "$(title_until "$id Renamed here")"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
exit "$RD_RC"

#!/usr/bin/env bash
# realdisplay: case
# Sync in the footer, clicked with a real pointer in nav and in the editor
# (plan 411, SYNCBUTTON). Found on a Mac on 2026-12-22: in nav a real click
# on Sync did nothing, because the list nav offers a press to had no Sync,
# and the specs called the action by its name.
#
# `sync-pin:ready` puts the button there with no computer behind it. This
# world has no identity, so a click that arrives cannot sign, starts no
# connection, and says in the footer's file zone that the sync did not
# finish. That line is what is measured, in pixels.
#
# At 1280x800 the button is where the golden `footer-sync-ready` draws it,
# around (1111, 790). In the editor the footer is laid out the same while
# nothing was typed.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23
export RD_WINDOW=1280x800

FILE_ZONE="600 16 72 782"   # w h x y

zone_moved() { # A B: how many pixels of the file zone differ
  read -r w h x y <<< "$FILE_ZONE"
  local n
  n=$(compare -metric AE -extract "${w}x$h+$x+$y" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}')
  echo "${n%%.*}"
}
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

press_sync_from() { # name, script
  export BURL_UI_SCRIPT="$2"
  rd_start
  rd_control_idle
  rd_shot before
  # The absence control: the same row, between the file zone and the bell.
  rd_click 800 790
  rd_shot beside
  rd_check_eq "$1: a click beside the button says nothing (px)" 0 "$(zone_moved before beside)"
  rd_cleanup
  rd_start
  rd_shot before
  rd_click 1111 790
  rd_shot after
  more_than "$1: a real click on Sync is answered in the footer (px)" 200 "$(zone_moved before after)"
  rd_check_eq "$1: the app is alive after the click" yes "$([ -e "/proc/$RD_APP_PID" ] && echo yes || echo no)"
  rd_cleanup
}

press_sync_from nav "expand-all,sync-pin:ready"
press_sync_from src "expand-all,sync-pin:ready,edit-body"

rm -rf "$cfg"
exit "${RD_RC:-0}"

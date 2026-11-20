#!/usr/bin/env bash
# realdisplay: case
# burl-mcp as a second real process (#428's fourth first case; #30, #311):
# with a note open in the real window, two separate burl-mcp processes
# each append a line to that note over JSON-RPC, and the window must
# redraw the body within a bounded deadline after each, and still be
# alive at the end.
#
# The render scenarios cannot see this: `remote-write:` merges through the
# app's own `@notes`, one process and one handle (`app_script.cr`), so
# `detect_external_change!`'s `data_version` poll is never what notices.
#
# TWO burl-mcp processes, not one, for `rd_sql_write`'s hazard (lib.sh): a
# connection that closes as the last writer can checkpoint and delete the
# -wal and -shm the app still has open, after which every later outside
# write is invisible to it. The first write would still be followed; only
# the second shows it.
#
# burl-mcp only ever opens this run's scratch notebook (`$RD_DB`), never the
# live one, and it is this checkout's build: `$BURL_MCP`, or
# `result-mcp/bin/burl-mcp` (`nix build .#burl-mcp --out-link result-mcp`).
# Without one the case refuses rather than passes.
#
# Geometry, read off `body-chip-absent`'s 800x450 frame: the body column is
# x 380-580, so the body region is 200x420 at 380,0.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

repo="$(cd ../../.. && pwd)"
BURL_MCP="${BURL_MCP:-$repo/result-mcp/bin/burl-mcp}"
[ -x "$BURL_MCP" ] || rd_die "no burl-mcp at $BURL_MCP -- run: nix build .#burl-mcp --out-link result-mcp (this checkout's, never an installed one)"

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
export BURL_UI_SCRIPT="expand-all,down,save"
export RD_WINDOW=800x450
BODY="200 420 380 0"   # w h x y

body_px() { compare -metric AE -extract "$(echo "$BODY" | awk '{print $1"x"$2"+"$3"+"$4}')" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}' | cut -d. -f1; }

# One burl-mcp process: initialize, then one tools/call, then EOF. Its
# whole stdout is kept, and the call's answer must carry no error.
mcp_append() { # id, text, tag
  local req="$RD_WORK/mcp-$3.in" out="$RD_WORK/mcp-$3.out"
  printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"realdisplay","version":"0"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"burl_note_append\",\"arguments\":{\"id\":$1,\"text\":\"$2\"}}}" >"$req"
  timeout 60 "$BURL_MCP" "$RD_DB" <"$req" >"$out" 2>"$RD_WORK/mcp-$3.err"
  local rc=$?
  grep -q '"id":2' "$out" || rd_die "burl-mcp ($3) answered no tools/call (rc $rc): $(tail -3 "$RD_WORK/mcp-$3.err")"
  if grep '"id":2' "$out" | grep -q '"isError":true\|"error":{'; then
    rd_die "burl-mcp ($3) refused the append: $(grep '"id":2' "$out" | cut -c1-300)"
  fi
  rd_note "burl-mcp ($3) exited $rc after appending"
}

# Polls the body until it differs from BEFORE, for at most DEADLINE
# seconds, shooting each try as NAME. Prints the seconds it took, or
# fails naming the deadline.
redrawn_within() { # before, name, deadline (whole seconds)
  local tenths=0
  while :; do
    kill -0 "$RD_APP_PID" 2>/dev/null || rd_die "burl exited after the outside write: $(tail -5 "$RD_WORK/app.log")"
    rd_shot "$2"
    [ "$(body_px "$1" "$2")" -gt 0 ] && { echo "$((tenths / 10)).$((tenths % 10))"; return 0; }
    [ "$tenths" -ge "$(($3 * 10))" ] && return 1
    sleep 0.5
    tenths=$((tenths + 5))
  done
}

rd_start
rd_control_idle

id=$(rd_sql "SELECT id FROM notes WHERE title = 'Getting started'")
[ -n "$id" ] || rd_die "no 'Getting started' note in the seeded tree"
rd_note "the open note is id $id"

rd_shot before
mcp_append "$id" "Appended by burl-mcp, first process." first
[ "$(rd_sql "SELECT count(*) FROM blocks WHERE note_id = $id AND text = 'Appended by burl-mcp, first process.'")" = 1 ] \
  || rd_die "the first append is not in the database"
if t=$(redrawn_within before after-first 10); then
  rd_note "the first outside write was drawn within ${t}s"
else
  rd_die "the window did not redraw the body within 10s of the first burl-mcp write (the database has it)"
fi

mcp_append "$id" "Appended by burl-mcp, second process." second
[ "$(rd_sql "SELECT count(*) FROM blocks WHERE note_id = $id AND text = 'Appended by burl-mcp, second process.'")" = 1 ] \
  || rd_die "the second append is not in the database"
if t=$(redrawn_within after-first after-second 10); then
  rd_note "the second outside write, from a new process after the first closed, was drawn within ${t}s"
else
  rd_die "the window did not redraw the body within 10s of the SECOND burl-mcp write: the first process's close may have cut the app off from the file (lib.sh, rd_sql_write's hazard)"
fi

kill -0 "$RD_APP_PID" 2>/dev/null || rd_die "burl is gone at the end"
[ -n "$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" search --pid "$RD_APP_PID" --onlyvisible 2>/dev/null | head -1)" ] \
  || rd_die "burl's window is gone at the end"
echo "ok: two burl-mcp processes wrote the open note, and the window drew each and stayed up"

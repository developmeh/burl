#!/usr/bin/env bash
# The S24 try for "a link finds its notebook on the network": what Paul does,
# what Paul should see, five minutes at most.
#
#   DRY=1 bash android/try-linklook.sh          prints the whole run, does nothing
#   BIN=/path/to/build/bin bash android/try-linklook.sh
#
# BIN holds burl-backend and burl-mcp of a build whose desktop answers a
# packet that asks for the service and the notebook's subtype together.
# The phone needs an APK built from the same tree.
#
# It serves a scratch notebook, made here with HOME and XDG of its own, on
# this network until Ctrl-C. No notebook of yours is opened. It needs UDP
# 5353 and the printed TCP port open to the phone.
set -euo pipefail

DRY=${DRY:-0}
PORT=${PORT:-7390}

say() { printf '\n== %s\n' "$*"; }
see() { printf '   you should see: %s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then printf '   would run: %s\n' "$*"; else "$@"; fi }
wait_for() { if [ "$DRY" = 1 ]; then printf '   (waits for Enter)\n'; else read -r -p "   Enter when done: " _; fi }

if [ "$DRY" != 1 ]; then
  : "${BIN:?BIN is the bin folder of the build to serve with}"
  [ -x "$BIN/burl-backend" ] && [ -x "$BIN/burl-mcp" ] || { echo "no burl-backend and burl-mcp in $BIN" >&2; exit 1; }
fi
BIN=${BIN:-BIN}

if [ "$DRY" = 1 ]; then
  dir=/tmp/linklook-try
else
  dir=$(mktemp -d /tmp/linklook-try.XXXXXX)
  mkdir -p "$dir/home" "$dir/config" "$dir/cache" "$dir/state" "$dir/data"
  export HOME="$dir/home" XDG_CONFIG_HOME="$dir/config" XDG_CACHE_HOME="$dir/cache"
  export XDG_STATE_HOME="$dir/state" XDG_DATA_HOME="$dir/data"
fi
book="$dir/linklook.burl"

say "0. Making a scratch notebook: a note 'Linklook' with a note 'Plans' under it, and a note under that"
call() { printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"burl_note_create","arguments":%s}}\n' "$1" "$2"; }
id_of() { sqlite3 "file:$book?mode=ro" "select id from notes where title='$1'"; }
if [ "$DRY" = 1 ]; then
  run "$BIN/burl-backend" create "$book"
  run "$BIN/burl-mcp" "$book" "(three burl_note_create calls)"
  link="burl://note/<32 of the note><8 of the notebook>"
else
  "$BIN/burl-backend" create "$book" > /dev/null
  make() { # arguments of one burl_note_create
    { printf '%s\n' '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"try","version":"0"}}}'
      call 1 "$1"; } | "$BIN/burl-mcp" "$book" >> "$dir/mcp.out"
  }
  make '{"title":"Linklook"}'
  make "{\"title\":\"Plans\",\"parent_id\":$(id_of Linklook)}"
  make "{\"title\":\"The linked note\",\"parent_id\":$(id_of Plans),\"body\":\"You followed the link.\"}"
  note=$(sqlite3 "file:$book?mode=ro" "select stable_id from notes where title='The linked note'")
  notebook=$(sqlite3 "file:$book?mode=ro" "select id from notebook_identity")
  [ -n "$note" ] && [ -n "$notebook" ] || { echo "the scratch notebook was not made; see $dir/mcp.out" >&2; exit 1; }
  link="burl://note/$note${notebook:0:8}"
fi
printf '   the link: %s\n' "$link"

say "1. Serving it (in the background; the code is asked for in step 4)"
if [ "$DRY" = 1 ]; then
  run "$BIN/burl-backend" serve "$book" --bind 0.0.0.0 --port "$PORT" --forks
else
  "$BIN/burl-backend" serve "$book" --bind 0.0.0.0 --port "$PORT" --forks > "$dir/serve.log" 2>&1 < /dev/null &
  serving=$!
  trap 'kill "$serving" 2>/dev/null || true' EXIT
  sleep 2
  kill -0 "$serving" 2>/dev/null || { cat "$dir/serve.log" >&2; exit 1; }
fi

say "2. Send the link to the phone (it arrives as a link from another app)"
run adb logcat -c
run adb shell am start -a android.intent.action.VIEW -d "'$link'" co.burl.droid
see "'This note is not on this phone', and a button 'Look on this network'. Nothing is searched yet."
wait_for

say "3. Tap 'Look on this network'"
see "'Looking on the network for its notebook...', then within 6 seconds one row, Linklook, marked 'not met before'"
see "if instead the screen is today's (Sync, Back to the tree): this phone cannot ask by subtype"
see "if 'No computer found...': tap Back to the tree, open Add a notebook. Listed there = the subtype"
see "question is not answered on this phone; not listed there = the network or the firewall"
wait_for
say "What the phone says about the search"
run adb logcat -d -s burl-browse

say "4. Tap the row"
see "the code screen, with 'not met before' and 'Type only the code ... itself is showing' above the code"
run "$BIN/burl-backend" code "$book"
wait_for

say "5. Type the code and Connect; follow what the phone asks"
see "'Pick what to carry', with Plans chosen, 'holds the linked note' under it"
wait_for

say "6. Pull"
see "the note 'You followed the link.' under 'Opened from a link'"
wait_for

say "Done, and the serve stops now. On the phone: Notebooks, remove Linklook. Here: $dir can be deleted."

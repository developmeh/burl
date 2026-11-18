#!/usr/bin/env bash
# mcp_openbusy.sh BURL_MCP BURL_BACKEND: burl-mcp started while another
# process holds the file's write lock (plan 281, OPENBUSY;
# checks.burl-mcp-openbusy). sqlite3 holds the lock from its own process,
# as a neighbouring burl-mcp or burl does in the fleet, and the real
# server is sent an `initialize`:
#
#   free     no lock: it answers initialize, and logs no wait (control);
#   waits    the lock held 8 s, past the 5-s busy timeout that used to
#            crash it: it logs its waits and answers once the lock goes;
#   budget   the lock held past a 1-s budget (BURL_MCP_OPEN_WAIT_S): it
#            exits 1 with "not started" by name, and no unhandled
#            exception.
set -uo pipefail
mcp="${1:?burl-mcp}"
backend="${2:?burl-backend}"
work="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
failed=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

db="$work/notes.burl"
"$backend" create "$db" >/dev/null 2>&1 || { echo "FAIL could not create $db"; exit 1; }
init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"openbusy-spec","version":"0"}}}'

hold() { # seconds: hold the write lock that long, from a process of its own
  ( echo "BEGIN IMMEDIATE;"; sleep "$1"; echo "ROLLBACK;" ) | sqlite3 "$db" &
  holder=$!
  sleep 0.5 # the BEGIN has run
}
serve() { # -> $work/out, $work/err, rc in $work/rc, seconds in $work/took
  local t0=$SECONDS
  printf '%s\n' "$init" | env -i HOME="$work" PATH="$PATH" ${BUDGET:+BURL_MCP_OPEN_WAIT_S=$BUDGET} \
    timeout 60 "$mcp" "$db" >"$work/out" 2>"$work/err"
  echo $? >"$work/rc"
  echo $((SECONDS - t0)) >"$work/took"
}
answered() { grep -q '"id":1' "$work/out" && grep -q '"result"' "$work/out"; }

# free: the control, no lock held.
serve
if answered && ! grep -q 'is busy' "$work/err"; then pass "free: answers initialize, no wait logged"; else fail "free" "rc $(cat "$work/rc"), out [$(head -c 200 "$work/out")], err [$(tail -3 "$work/err")]"; fi

# waits: the lock held 8 s.
hold 8
serve
wait "$holder" 2>/dev/null
if answered && grep -q "$db is busy: another process holds its write lock" "$work/err" && [ "$(cat "$work/took")" -ge 7 ] && [ "$(cat "$work/took")" -le 25 ]; then
  pass "waits: the lock held 8 s, it waits ($(grep -c 'is busy' "$work/err") line(s) logged) and answers after $(cat "$work/took") s"
else
  fail "waits" "rc $(cat "$work/rc") after $(cat "$work/took") s, out [$(head -c 200 "$work/out")], err [$(tail -4 "$work/err" | tr '\n' '|')]"
fi

# budget: the lock held 20 s against a 1-s budget.
hold 20
BUDGET=1 serve
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
if [ "$(cat "$work/rc")" = 1 ] && grep -q 'still, after waiting 1.0 s; not started' "$work/err" && ! grep -q 'Unhandled exception' "$work/err" && ! answered; then
  pass "budget: past a 1-s budget it exits 1 by name after $(cat "$work/took") s, with no unhandled exception"
else
  fail "budget" "rc $(cat "$work/rc") after $(cat "$work/took") s, err [$(tail -4 "$work/err" | tr '\n' '|')]"
fi

echo "mcp_openbusy: $([ $failed = 0 ] && echo "every case passed" || echo FAILED)"
exit $failed

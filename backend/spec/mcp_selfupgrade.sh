#!/usr/bin/env bash
# mcp_selfupgrade.sh MCP_A MCP_B BACKEND: a running burl-mcp hands its
# session to a newer installed build (MCPSELFUPGRADE, plan 284;
# checks.burl-mcp-selfupgrade). A and B are the same source built at two
# release versions, A older. Each arm starts a real server on a fixture
# notebook, speaks JSON-RPC down its stdin, and reads its stdout:
#
#   swap     the launch symlink flips from A to B between requests: the
#            next request, and one pipelined right behind it, are answered
#            by B in the same pid, the first carrying "took over"; each
#            write lands once; no fd onto the notebook survives the exec
#   never-down  the symlink flips back to A: B keeps serving
#   newer-file  the notebook is stamped past A, A was launched by its store
#            path, B is first on PATH: the next write goes to B (trigger
#            newer_file) and lands once
#   newer-file-none  the same with nothing newer than A installed: the write
#            is refused, naming what was looked at, and nothing lands
#   exec-fails  the symlink points at a build that answers --version as
#            newer and cannot be executed: A answers, and says why
set -uo pipefail
mcp_a="${1:?burl-mcp A}"
mcp_b="${2:?burl-mcp B}"
backend="${3:?burl-backend}"
work="$(mktemp -d)"
server=
cleanup() {
  [ -n "$server" ] && kill "$server" 2>/dev/null
  exec 3>&- 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT
failed=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failed=1; }

version_a="$("$mcp_a/bin/burl-mcp" --version | cut -d" " -f2)"
version_b="$("$mcp_b/bin/burl-mcp" --version | cut -d" " -f2)"
echo "A is $version_a, B is $version_b"
mkdir -p "$work/bin" "$work/run" "$work/home"
export HOME="$work/home" XDG_RUNTIME_DIR="$work/run"

# start LAUNCH: a server on a fresh notebook, started through LAUNCH, with
# $work/bin first on PATH. Its pid is $server; fd 3 writes its stdin.
start() {
  db="$work/notes.burl"
  rm -f "$db" "$db"-* "$work/out" "$work/err" "$work/in"
  "$backend" create "$db" >/dev/null 2>&1 || { echo "FAIL could not create $db"; exit 1; }
  mkfifo "$work/in"
  PATH="$work/bin:$PATH" "$1" "$db" <"$work/in" >"$work/out" 2>"$work/err" &
  server=$!
  exec 3>"$work/in"
  send '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"selfupgrade-spec","version":"0"}}}'
  await 1 || { echo "FAIL $1 never answered initialize"; cat "$work/err"; exit 1; }
}
stop() {
  exec 3>&-
  wait "$server" 2>/dev/null
  server=
}
send() { printf '%s\n' "$@" >&3; }
# Both requests in one write, as a client pipelining them sends them.
send_together() { printf '%s\n%s\n' "$1" "$2" >&3; }
await() { # id: wait up to 20 s for its response
  local i
  for i in $(seq 200); do
    grep -q "\"id\":$1," "$work/out" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}
response() { grep "\"id\":$1," "$work/out"; }
call() { # id tool arguments-json
  printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$1" "$2" "$3"
}
titled() { sqlite3 "$db" "SELECT COUNT(*) FROM notes WHERE title = '$1'"; }
# The fds the server holds onto the notebook and its sidecars.
notebook_fds() { ls -l "/proc/$server/fd" 2>/dev/null | grep -c "$db"; }
exe() { readlink "/proc/$server/exe"; }

# --- swap, and never down
ln -sfn "$mcp_a/bin/burl-mcp" "$work/bin/burl-mcp"
start "$work/bin/burl-mcp"
send '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
send "$(call 3 burl_note_create '{"title":"before"}')"
await 3
pid_before=$server
fds_before=$(notebook_fds)
exe_before=$(exe)
ln -sfn "$mcp_b/bin/burl-mcp" "$work/bin/burl-mcp"
send_together "$(call 4 burl_note_create '{"title":"after"}')" '{"jsonrpc":"2.0","id":5,"method":"ping"}'
if await 4 && await 5; then
  took="$(response 4 | jq -r '.result.content[1].text // empty')"
  fds_after=$(notebook_fds)
  echo "fds onto the notebook: $fds_before in A before the swap, $fds_after in B after it"
  echo "exe: $exe_before, then $(exe)"
  if [ "$took" != "burl-mcp $version_b took over this session from $version_a." ]; then
    fail swap "the first answer after the flip says '$took'"
  elif [ "$(exe)" != "$mcp_b/bin/burl-mcp" ] || ! kill -0 "$pid_before" 2>/dev/null; then
    fail swap "pid $pid_before is not running B: $(exe)"
  elif [ "$(titled before)" != 1 ] || [ "$(titled after)" != 1 ]; then
    fail swap "writes landed $(titled before) and $(titled after) times, not once each"
  elif [ "$fds_after" -gt "$fds_before" ]; then
    fail swap "B holds $fds_after fds onto the notebook against A's $fds_before: one survived the exec"
  elif ! grep -q "took over this session from $version_a" "$work/err"; then
    fail swap "stderr does not say B took over"
  else
    pass swap
  fi
else
  fail swap "requests 4 and 5 were not both answered"; cat "$work/err"
fi
ln -sfn "$mcp_a/bin/burl-mcp" "$work/bin/burl-mcp"
send "$(call 6 burl_tree '{}')"
if await 6 && [ "$(exe)" = "$mcp_b/bin/burl-mcp" ] && [ "$(response 6 | jq '.result.content | length')" = 1 ]; then
  pass never-down
else
  fail never-down "after flipping back to A, the server is $(exe)"
fi
stop

# --- newer-file: A by its store path, B first on PATH. B opens the stamped
# file fresh, where a format number alone is bookkeeping and not a refusal
# (ADR-0025), so B can write it: the write lands once, through B.
ln -sfn "$mcp_b/bin/burl-mcp" "$work/bin/burl-mcp"
start "$mcp_a/bin/burl-mcp"
send "$(call 2 burl_note_create '{"title":"first"}')"
await 2
current=$(sqlite3 "$db" 'PRAGMA user_version')
sqlite3 "$db" "PRAGMA user_version = $((current + 1))"
send "$(call 3 burl_note_create '{"title":"through B"}')"
if await 3; then
  took="$(response 3 | jq -r '.result.content[1].text // empty')"
  if ! grep -q "trigger: newer_file" "$work/err"; then
    fail newer-file "A did not hand over on the moved format"; cat "$work/err"
  elif [ "$(exe)" != "$mcp_b/bin/burl-mcp" ]; then
    fail newer-file "the server is $(exe), not B"
  elif [ "$took" != "burl-mcp $version_b took over this session from $version_a." ]; then
    fail newer-file "the answer says '$took'"
  elif [ "$(titled 'through B')" != 1 ]; then
    fail newer-file "the write landed $(titled 'through B') times, not once"
  else
    pass newer-file
  fi
else
  fail newer-file "request 3 was not answered"; cat "$work/err"
fi
stop

# --- newer-file-none: the same, with nothing newer than A installed
ln -sfn "$mcp_a/bin/burl-mcp" "$work/bin/burl-mcp"
start "$mcp_a/bin/burl-mcp"
current=$(sqlite3 "$db" 'PRAGMA user_version')
sqlite3 "$db" "PRAGMA user_version = $((current + 1))"
send "$(call 2 burl_note_create '{"title":"refused"}')"
if await 2; then
  if [ "$(exe)" != "$mcp_a/bin/burl-mcp" ]; then
    fail newer-file-none "the server is $(exe), not A"
  elif ! response 2 | grep -q "No newer burl-mcp was found to take over"; then
    fail newer-file-none "the answer does not say no newer build was found: $(response 2)"
  elif [ "$(titled refused)" != 0 ]; then
    fail newer-file-none "the refused write landed in the note"
  else
    pass newer-file-none
  fi
else
  fail newer-file-none "request 2 was not answered"; cat "$work/err"
fi
stop

# --- exec-fails: a candidate that answers as newer and cannot be run
cat >"$work/bin/broken" <<'EOF'
#!/bin/sh
echo "burl-mcp 99.0.0"
chmod -x "$0"
EOF
chmod +x "$work/bin/broken"
ln -sfn "$mcp_a/bin/burl-mcp" "$work/bin/burl-mcp"
start "$work/bin/burl-mcp"
ln -sfn "$work/bin/broken" "$work/bin/burl-mcp"
send "$(call 2 burl_note_create '{"title":"kept by A"}')"
if await 2 && [ "$(exe)" = "$mcp_a/bin/burl-mcp" ] && [ "$(titled 'kept by A')" = 1 ] \
  && grep -q "could not hand over to $work/bin/broken" "$work/err"; then
  pass exec-fails
else
  fail exec-fails "A did not answer by itself, or did not say why"; cat "$work/err"
fi
stop

exit "$failed"

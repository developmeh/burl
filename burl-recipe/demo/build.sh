#!/usr/bin/env bash
# build.sh OUT.burl
#
# Builds the recipes demo notebook (plan 430) from the text beside this
# script: one file per note under notes/, its place in the tree and its
# format in notes.tsv, and the files it attaches under files/, listed in
# attachments.tsv. A change to the recipe language updates these files,
# and this script rebuilds the demo from them.
#
# OUT must not exist: the script makes a new notebook there and refuses
# any path that is already a file, so it can never write into a notebook
# someone uses. burl-mcp runs with HOME, the XDG directories and the
# router socket in a scratch folder beside OUT, so it reaches no other
# notebook either.
#
# It uses `burl-backend` and `burl-mcp` from PATH, or BURL_BACKEND and
# BURL_MCP when set; to see a branch's recipe language, point them at
# that branch's build. It needs jq.
#
# A recipe runs only once this machine has accepted it, and acceptance
# is a person's act in the app, so the built notebook starts with every
# recipe unaccepted.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${1:?usage: build.sh OUT.burl}"
backend="${BURL_BACKEND:-burl-backend}"
mcp="${BURL_MCP:-burl-mcp}"

case "$out" in *.burl) ;; *) echo "build.sh: OUT must end in .burl: $out" >&2; exit 2 ;; esac
if [ -e "$out" ] || [ -e "$out-wal" ]; then
  echo "build.sh: refusing: $out already exists, and the demo is only ever built into a new file" >&2
  exit 2
fi
command -v jq >/dev/null || { echo "build.sh: needs jq" >&2; exit 2; }

scratch="$(mktemp -d "$(dirname "$out")/.burl-demo-home.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/home" "$scratch/run"
isolated=(env -i PATH="$PATH" HOME="$scratch/home" XDG_CONFIG_HOME="$scratch/home/.config"
  XDG_STATE_HOME="$scratch/home/.local/state" XDG_CACHE_HOME="$scratch/home/.cache"
  XDG_DATA_HOME="$scratch/home/.local/share" XDG_RUNTIME_DIR="$scratch/run"
  BURL_ROUTER_SOCKET="$scratch/run/router.sock")

"${isolated[@]}" "$backend" create "$out" >/dev/null

coproc MCP { "${isolated[@]}" "$mcp" "$out" --attach-root "$here/files" 2>"$scratch/mcp.log"; }
seq=0
result=

# Sends one JSON-RPC request and leaves its result's text in `result`,
# refusing on an error so a demo never comes out half built. It is never
# run inside `$( )`: bash closes a coprocess's pipes in a subshell.
call() {
  local name="$1" args="$2" reply
  seq=$((seq + 1))
  jq -cn --arg n "$name" --argjson a "$args" --argjson id "$seq" \
    '{jsonrpc:"2.0",id:$id,method:"tools/call",params:{name:$n,arguments:$a}}' >&"${MCP[1]}"
  IFS= read -r reply <&"${MCP[0]}"
  if jq -e '.error or .result.isError' <<<"$reply" >/dev/null; then
    echo "build.sh: $name failed: $reply" >&2
    exit 1
  fi
  result="$(jq -r '.result.content[0].text' <<<"$reply")"
}

echo '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"burl-demo-build","version":"0"}}}' >&"${MCP[1]}"
IFS= read -r _ <&"${MCP[0]}"
echo '{"jsonrpc":"2.0","method":"notifications/initialized"}' >&"${MCP[1]}"

# notes.tsv lists every parent before its children, so each note's new
# id is known by the time a child names it. A root note's parent is `-`,
# since `read` would merge an empty tab-separated field into the next.
declare -A made
while IFS=$'\t' read -r id parent format file title; do
  [ "$id" = id ] && continue
  args="$(jq -cn --arg t "$title" --arg f "$format" --rawfile b "$here/notes/$file" '{title:$t,format:$f,body:$b}')"
  if [ "$parent" != - ]; then
    args="$(jq -c --argjson p "${made[$parent]:?note $id names parent $parent before it was made}" '. + {parent_id:$p}' <<<"$args")"
  fi
  call burl_note_create "$args"
  made[$id]="$(jq -r '.id' <<<"$result")"
done <"$here/notes.tsv"

while IFS=$'\t' read -r note file; do
  [ "$note" = note ] && continue
  call burl_attachment_add "$(jq -cn --argjson n "${made[$note]}" --arg p "$here/files/$file" '{note_id:$n,path:$p}')"
done <"$here/attachments.tsv"

exec {MCP[1]}>&-
wait "$MCP_PID" || true
echo "build.sh: built $out with ${#made[@]} notes"

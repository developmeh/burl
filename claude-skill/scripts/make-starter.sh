#!/usr/bin/env bash
# make-starter.sh <new-file.burl>
#
# Builds the starter notebook from this skill's text: a NEW file, never a
# copy of anyone's notebook. burl's flake runs it when it builds the skill
# (nix/claude-skill/flake-module.nix), so assets/starter.burl always matches
# the references and the schema of the burl it was built with:
#
#   BURL_HOSTNAME=starter BURL_DEVICE_ID=starter scripts/make-starter.sh assets/starter.burl
#
# Needs burl-backend, burl-mcp and jq on PATH. Writes the ids of the notes
# that carry guidance to <file>.guidance-ids, and accepts that guidance on
# this machine (another machine accepts it again: bootstrap.sh does).
set -euo pipefail
out=${1:?usage: make-starter.sh <new-file.burl>}
[ ! -e "$out" ] || { echo "$out exists; refusing to touch it" >&2; exit 1; }
skill=$(cd "$(dirname "$0")/.." && pwd)
tpl=$skill/assets/templates
ref=$skill/references

# Every write records the host that made it: record a placeholder, not this
# machine's name, since the file is shared.
export BURL_HOSTNAME=${BURL_HOSTNAME:-starter} BURL_DEVICE_ID=${BURL_DEVICE_ID:-starter}
burl-backend create "$out" >/dev/null 2>&1

# One tools/call on its own burl-mcp process; prints the tool's JSON answer.
call() {
  local name=$1 args=$2
  printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"make-starter","version":"1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    "$(jq -cn --arg n "$name" --argjson a "$args" '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:$n,arguments:$a}}')" |
    burl-mcp "$out" 2>/dev/null | jq -c 'select(.id==2)' | {
      read -r line
      if [ "$(jq -r '.result.isError // false' <<<"$line")" = true ] || [ -z "$line" ]; then
        echo "FAILED $name: $line" >&2; exit 1
      fi
      jq -r '.result.content[0].text' <<<"$line"
    }
}

# create <parent id or ""> <title> <body file or ""> [format] -> prints the new id
create() {
  local parent=$1 title=$2 file=$3 fmt=${4:-markdown} args
  args=$(jq -cn --arg t "$title" --arg f "$fmt" --arg b "$( [ -n "$file" ] && cat "$file" || true)" --arg p "$parent" \
    '{title:$t, format:$f, body:$b} + (if $p == "" then {} else {parent_id:($p|tonumber)} end)')
  call burl_note_create "$args" | jq -r '.id'
}

guide() {  # guide <note id> <markdown file>
  call burl_guidance_write "$(jq -cn --argjson id "$1" --rawfile g "$2" '{id:$id, lines:($g | rtrimstr("\n") | split("\n"))}')" >/dev/null
  echo "$1" >>"$out.guidance-ids"
}

body() { local f; f=$(mktemp); printf '%s\n' "$1" >"$f"; echo "$f"; }

: >"$out.guidance-ids"
product=$(create "" "Product" "$(body 'How work gets decided. Read this note'"'"'s guidance (burl_guidance_read) before deciding anything; its children are the Roadmap and Discussion.')")
guide "$product" "$ref/sop-product.md"
create "$product" "Roadmap" "$(body 'Plans in order, each linking to its plan note. The owner ranks it; an unranked plan stays unranked.

1. [[TEMPLATE -- PLAN -- <theme>]] -- example entry: <status>')" >/dev/null
create "$product" "Discussion" "$(body 'Open conversations with the owner that are not yet a plan.')" >/dev/null

work=$(create "" "Work" "$(body 'How work gets done. Read this note'"'"'s guidance before any work; its children are Plans and Handoffs.')")
guide "$work" "$ref/sop-work.md"
plans=$(create "$work" "Plans" "$(body 'Every plan, in Active while a lane works it and Backlog otherwise. Read this note'"'"'s guidance before writing one.')")
guide "$plans" "$ref/sop-plans.md"
create "$plans" "Active" "$(body 'Plans a lane is working now.')" >/dev/null
backlog=$(create "$plans" "Backlog" "$(body 'Plans waiting their turn, ranked on the Roadmap.')")
plan=$(create "$backlog" "TEMPLATE -- PLAN -- <theme>" "$tpl/plan.md")
slice=$(create "$plan" "TEMPLATE -- SLICE A1 -- <what a person can do>" "$tpl/slice.md")
review=$(create "$slice" "TEMPLATE -- REVIEW <YYYY-MM-DD> -- <subject>" "$tpl/review.md")
call burl_question_ask "$(jq -cn --argjson id "$review" '{note_id:$id, title:"<the question, one line>", kind:"single", options:["<the recommended option> (recommended)", "<another option>"], other:true}')" >/dev/null
create "$slice" "TEMPLATE -- lane-example -- A1: <what it builds> (<YYYY-MM-DD>)" "$tpl/todo.txt" todotxt >/dev/null
handoffs=$(create "$work" "Handoffs" "$(body 'One note per ended session, written at merge: what it did, what it left undone and why, and what a successor needs.')")
create "$handoffs" "TEMPLATE -- HANDOFF <YYYY-MM-DD> -- <session>: <what it did>" "$tpl/handoff.md" >/dev/null

while read -r id; do burl-backend guidance "$out" "$id" accept >/dev/null 2>&1; done <"$out.guidance-ids"
echo "made $out; guidance on notes $(tr '\n' ' ' <"$out.guidance-ids")accepted"

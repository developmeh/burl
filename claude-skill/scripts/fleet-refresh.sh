#!/usr/bin/env bash
# fleet-refresh.sh <session-name> <handoff-note-id> [--clear] [--send]
#
# Refreshes a session that has finished a unit and written its handoff: types
# /clear into its pane, then sends it a kickoff that points at the handoff.
# Run only after the session has said it is ready and gone idle; typed input
# queues behind a running turn and arrives later, into whatever is then asked.
#
# Grants. With none, a run is read-only: it resolves the pane, reads whether
# the session is busy, and prints the plan. Each side effect needs its flag,
# and a run that lacks one refuses and names it:
#   --clear   type /clear into the pane, through zpane.sh (its empty-prompt
#             probe, which refuses over a draft or a suggestion it cannot tell)
#   --send    deliver the kickoff to the session's socket, through fleet-brief.sh
# The kickoff goes only after the clear is seen to have happened: the screen
# must have CHANGED and the session read idle again. Not seen, no kickoff.
# That check, and the typing, are not yet exercised against a live pane; try
# them on a scratch session first.
#
# It refuses a busy session, and one whose screen it cannot read ("unknown":
# neither the busy nor the idle footer), the pane it runs in, a name that
# matches no pane or several, and a handoff id that is not a number.
#
# /clear does NOT restart MCP servers: the session keeps the burl-mcp it
# started with. The kickoff says so; fleet-mcp.sh lists the stale ones and
# prints the fix (/mcp -> the server -> Reconnect).
#
# Environment: FLEET_SENDER (who the kickoff says sent it, default
# burl-coordinator), FLEET_REFRESH_WAIT (seconds to see the clear, default 20),
# FLEET_ZPANE, FLEET_BRIEF (default: zpane.sh and fleet-brief.sh beside this).
# Exit: 0 done (or planned), 1 refused or not done, 2 usage.
set -uo pipefail
usage() { echo "usage: fleet-refresh.sh <session-name> <handoff-note-id> [--clear] [--send]" >&2; exit 2; }
name=""; note=""; clear=0; send=0
while [ $# -gt 0 ]; do
  case $1 in
    --clear) clear=1 ;;
    --send) send=1 ;;
    -h | --help) usage ;;
    -*) echo "unknown flag $1" >&2; usage ;;
    *) if [ -z "$name" ]; then name=$1; elif [ -z "$note" ]; then note=$1; else usage; fi ;;
  esac
  shift
done
[ -n "$name" ] && [ -n "$note" ] || usage
case $note in *[!0-9]*) echo "the handoff note id must be a number, not '$note'" >&2; exit 2 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/fleet-lib.sh"
fleet_need_proc fleet-refresh.sh || exit 1

pane=$(fleet_pane_of "$name") || exit 1
if [ "$pane" = "terminal_${ZELLIJ_PANE_ID:-}" ]; then echo "that is this pane; refusing to refresh myself" >&2; exit 1; fi
state=$(fleet_screen_state "$pane")
case $state in
  idle) ;;
  busy) echo "$name ($pane) is busy: a turn is running. Wait for its idle notice; nothing was typed or sent." >&2; exit 1 ;;
  *) echo "cannot tell whether $name ($pane) is busy (its footer shows neither marker); refusing. Nothing was typed or sent." >&2; exit 1 ;;
esac

# A second look that needs no pane: Claude Code's own status for the session.
# Either source saying busy refuses. "shell" (a background shell is running) is
# not a running turn, so it does not refuse, and is said.
cpid=$(fleet_session_pid "${pane#terminal_}" "$(fleet_proc_table)") || cpid=""
sstatus=""; [ -n "$cpid" ] && sstatus=$(fleet_session_status "$cpid")
[ -n "$sstatus" ] || echo "note: Claude Code's own status for $name could not be read (no jq or no session file); only its screen was checked" >&2
case $sstatus in
  busy) echo "$name ($pane) is busy: Claude Code's own status for it reads busy (its screen read idle). Nothing was typed or sent." >&2; exit 1 ;;
  shell) echo "note: $name has a background shell running; refreshing does not stop it" >&2 ;;
esac

sender=${FLEET_SENDER:-burl-coordinator}
if [ "$clear" = 1 ]; then
  lead="after /clear: your context was cleared and you are $name."
  tail_mcp=" Your MCP servers were NOT restarted by the clear; if a notebook write is refused, run fleet-mcp.sh and Reconnect the stale server."
else
  lead="WITHOUT a /clear: your context was NOT cleared (nothing was typed into your pane) and you are $name."
  tail_mcp=""
fi
kick="Kickoff sent by $sender at Paul's request (fleet-refresh.sh), $lead$tail_mcp Read your handoff, burl note $note (burl_note_read $note), and follow it. Your first reply confirms your model and a complete:true guidance read."

if [ "$clear" != 1 ] || [ "$send" != 1 ]; then
  echo "plan for $name ($pane, idle): type /clear; then send the kickoff:"
  echo "  $kick"
  [ "$clear" = 1 ] || echo "nothing was typed: /clear needs --clear"
  [ "$send" = 1 ] || echo "nothing was sent: the kickoff needs --send"
  # One grant alone does only its half, and says what is left.
  [ "$clear" = 1 ] || [ "$send" = 1 ] || exit 0
fi

if [ "$clear" = 1 ]; then
  # The screen WITHOUT its prompt line: typing "/clear" changes only that line,
  # so only the conversation vanishing counts as the clear having happened.
  body() { zellij action dump-screen --pane-id "$pane" 2>/dev/null | grep -v "^❯" | cksum; }
  before=$(body)
  bash "${FLEET_ZPANE:-$here/zpane.sh}" "$pane" --type "/clear" || { echo "/clear was not typed (zpane.sh refused); no kickoff sent" >&2; exit 1; }
  wait=${FLEET_REFRESH_WAIT:-20}; waited=0; seen=0
  while [ "$waited" -lt "$wait" ]; do
    sleep 1; waited=$((waited + 1))
    after=$(body)
    if [ "$after" != "$before" ] && [ "$(fleet_screen_state "$pane")" = idle ]; then seen=1; break; fi
  done
  if [ "$seen" != 1 ]; then
    echo "typed /clear into $pane but did not see the screen change and go idle within ${wait}s; no kickoff sent. Look at the pane." >&2
    exit 1
  fi
  echo "cleared $pane (screen changed, session idle)"
  [ "$send" = 1 ] || { echo "kickoff not sent: it needs --send"; exit 0; }
fi

# --send only (no --clear): the session was not cleared, so say so.
[ "$clear" = 1 ] || echo "note: --send without --clear: the session's context is NOT cleared"
tmp=$(mktemp)
printf '%s\n' "$kick" >"$tmp"
bash "${FLEET_BRIEF:-$here/fleet-brief.sh}" "$name" "$tmp" --send
rc=$?
rm -f "$tmp"
exit $rc

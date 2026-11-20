#!/usr/bin/env bash
# fleet-brief.sh <session-name> <brief-file> [--send] [--launch lane|support|reviewer]
#
# Briefs a fleet session by name once its messaging socket exists. The pane is
# found by its title (fleet-pane.sh's lookup), the session's socket by the
# pane's process tree: the claude process in that pane is the pid its socket
# <pid>.sock is named for (measured 2026-11-20 on the live fleet).
#
# Grants. With none, a run is read-only: it resolves the pane and the socket,
# waits for them, and prints what it WOULD deliver. Each side effect needs its
# flag, and a script that lacks one refuses and names it:
#   --send     deliver the brief to the session's socket
#   --launch K run fleet-launch.sh K <name> first (opens a pane), then wait for
#              the session. Refused when a pane already carries that title.
#
# Delivery is the socket tool's (cc-uds's cc-send, or FLEET_CC_SEND), called with
# --no-auth and with CLAUDE_CODE_MESSAGING_TOKEN removed from its environment:
# on Linux the receiver identifies the sender by process evidence, so a token is
# not needed, and this script never reads, guesses or forwards one (its own
# session's token is not another session's). It delivers ONCE and never
# retries, since a second send would brief twice. A zero exit means the bytes
# were written to the socket; it does not mean the session read them. Watch
# ListAgents or the session's first reply.
#
# It refuses the pane it runs in, an empty or oversize (over 100000 bytes)
# brief, and a name matching no pane or several.
#
# Environment: FLEET_BRIEF_WAIT (seconds to wait for the session, default 60),
# FLEET_BRIEF_POLL (seconds between looks, default 1), FLEET_CC_SEND,
# FLEET_LAUNCH (default: fleet-launch.sh beside this script).
# Exit: 0 delivered (or, with no --send, resolved), 1 refused or not delivered,
# 2 usage.
set -uo pipefail
usage() { echo "usage: fleet-brief.sh <session-name> <brief-file> [--send] [--launch lane|support|reviewer]" >&2; exit 2; }
name=""; file=""; send=0; kind=""
while [ $# -gt 0 ]; do
  case $1 in
    --send) send=1 ;;
    --launch) shift; kind=${1:-}; case $kind in lane | support | reviewer) ;; *) echo "--launch takes lane, support or reviewer" >&2; usage ;; esac ;;
    -h | --help) usage ;;
    -*) echo "unknown flag $1" >&2; usage ;;
    *) if [ -z "$name" ]; then name=$1; elif [ -z "$file" ]; then file=$1; else usage; fi ;;
  esac
  shift
done
[ -n "$name" ] && [ -n "$file" ] || usage
# shellcheck source=/dev/null
. "$(dirname "$0")/fleet-lib.sh"
fleet_need_proc fleet-brief.sh || exit 1

[ -r "$file" ] || { echo "cannot read the brief $file" >&2; exit 1; }
size=$(wc -c <"$file" | tr -d ' ')
[ "$size" -gt 0 ] || { echo "the brief $file is empty" >&2; exit 1; }
[ "$size" -le 100000 ] || { echo "the brief is $size bytes; over 100000 is too long for one message (cc-send passes it as an argument)" >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
if [ -n "$kind" ]; then
  if fleet_panes | awk -F'\t' -v w="$name" '$3 == w { f = 1 } END { exit !f }'; then
    echo "a pane is already titled '$name'; refusing to launch a second (brief it without --launch)" >&2; exit 1
  fi
  bash "${FLEET_LAUNCH:-$here/fleet-launch.sh}" "$kind" "$name" || { echo "fleet-launch.sh failed; nothing was briefed" >&2; exit 1; }
fi

# Wait, with a deadline, for the pane to carry the name and its session to have a socket.
wait=${FLEET_BRIEF_WAIT:-60}; poll=${FLEET_BRIEF_POLL:-1}; waited=0; pane=""; sock=""; why="no pane is titled '$name'"
while :; do
  if pane=$(fleet_pane_of "$name" 2>/dev/null); then
    if sock=$(fleet_socket_of "$pane"); then break; fi
    why="$pane has no session with a messaging socket yet"
  else
    # None yet is waited for; several is final.
    if [ "$(fleet_panes | awk -F'\t' -v w="$name" '$3 == w' | grep -c .)" -gt 1 ]; then fleet_pane_of "$name" >/dev/null; exit 1; fi
    why="no pane is titled '$name'"
  fi
  [ "$waited" -lt "$wait" ] || { echo "gave up after ${wait}s: $why. Nothing was delivered." >&2; exit 1; }
  sleep "$poll"; waited=$((waited + poll))
done
if [ "$pane" = "terminal_${ZELLIJ_PANE_ID:-}" ]; then echo "that is this pane; refusing to brief myself" >&2; exit 1; fi

if [ "$send" != 1 ]; then
  echo "would deliver $size bytes from $file to $name ($pane), socket $sock"
  echo "nothing was sent: delivery needs --send"
  exit 0
fi
ccs=$(fleet_cc_send) || { echo "no cc-send: set FLEET_CC_SEND, or put cc-send on PATH (cc-uds/bin/cc-send)" >&2; exit 1; }
text=$(cat "$file")
if env -u CLAUDE_CODE_MESSAGING_TOKEN "$ccs" "$sock" "$text" --no-auth; then
  echo "delivered $size bytes to $name ($pane), socket $sock: written to the socket, not confirmed read; watch ListAgents or its first reply"
  exit 0
fi
echo "cc-send failed: the brief may NOT have been delivered; do not assume either way, and look at the session before sending again" >&2
exit 1

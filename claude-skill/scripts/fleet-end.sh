#!/usr/bin/env bash
# fleet-end.sh <pid> [--dry-run]
#
# Ends one fleet session and closes its pane. Run by the coordinator, only
# after the session has folded its TODO note, written its handoff, and gone
# idle (wait for the idle notice; never end a session mid-turn).
#
# The pid is the session's own: its messaging socket is named <pid>.sock.
# The pane comes from ZELLIJ_PANE_ID in that pid's environment, read at the
# moment of use, because a restarted session has a new pid. It kills by pid,
# never by pattern: a `pkill -f` pattern matches its own shell and the
# neighbours' command lines too.
set -uo pipefail
pid=${1:-}; dry=${2:-}
case $pid in '' | *[!0-9]*) echo "usage: fleet-end.sh <pid> [--dry-run]" >&2; exit 2 ;; esac
[ -e "/proc/$pid" ] || { echo "no process $pid" >&2; exit 1; }
pane=$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | sed -n 's/^ZELLIJ_PANE_ID=//p')
[ -n "$pane" ] || { echo "process $pid has no ZELLIJ_PANE_ID; refusing" >&2; exit 1; }
[ "terminal_$pane" != "terminal_${ZELLIJ_PANE_ID:-}" ] || { echo "that is this pane; refusing" >&2; exit 1; }
echo "process $pid: $(tr '\0' ' ' <"/proc/$pid/cmdline"), pane terminal_$pane"
if [ "$dry" = --dry-run ]; then
  echo "would run: kill $pid; wait for /proc/$pid to go; zellij action close-pane --pane-id terminal_$pane"
  exit 0
fi
kill "$pid"
for _ in $(seq 1 30); do [ -e "/proc/$pid" ] || break; sleep 1; done
[ -e "/proc/$pid" ] && { echo "process $pid still alive after 30 s; pane left open" >&2; exit 1; }
zellij action close-pane --pane-id "terminal_$pane"
echo "ended $pid and closed terminal_$pane"

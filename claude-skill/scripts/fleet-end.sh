#!/usr/bin/env bash
# fleet-end.sh <pid> [--end]
#
# Ends one fleet session and closes its pane. Run by the coordinator, only
# after the session has folded its TODO note, written its handoff, and gone
# idle (wait for the idle notice; never end a session mid-turn).
#
# Grants: none by default. A run without --end is read-only: it says what it
# would do and does it not. --end kills the process and closes the pane.
# (--dry-run is still accepted, and is the default.)
#
# The pid is the session's own: its messaging socket is named <pid>.sock, and
# that socket is the evidence it is a claude session. A process that merely
# carries ZELLIJ_PANE_ID is not enough: the session's children inherit it (its
# burl-mcp servers), and killing one and closing the pane would end the whole
# session. The process name cannot tell them apart either (the binary is
# wrapped), so a pid with no <pid>.sock in the sockets folder is refused.
# The pane comes from ZELLIJ_PANE_ID in that pid's environment, read at the
# moment of use, because a restarted session has a new pid. It kills by pid,
# never by pattern: a `pkill -f` pattern matches its own shell and the
# neighbours' command lines too.
#
# Linux only: the pane id is read from /proc, which macOS does not have.
# There it refuses, and the session is ended and its pane closed by hand.
# BURL_PROC_DIR stands in for /proc, FLEET_SOCK_DIR for the sockets folder
# (default /run/user/<uid>/cc-socks) in burl's own checks.
set -uo pipefail
pid=""; end=0
for a in "$@"; do
  case $a in
    --end) end=1 ;;
    --dry-run) end=0 ;;
    *[!0-9]* | '') pid="" ; echo "usage: fleet-end.sh <pid> [--end]" >&2; exit 2 ;;
    *) pid=$a ;;
  esac
done
[ -n "$pid" ] || { echo "usage: fleet-end.sh <pid> [--end]" >&2; exit 2; }
# shellcheck source=/dev/null
. "$(dirname "$0")/fleet-lib.sh"
proc=${BURL_PROC_DIR:-/proc}
[ -d "$proc/self" ] || { echo "fleet-end.sh reads the session's pane id from /proc, which this system does not have: end the session and close its pane by hand." >&2; exit 1; }
[ -e "$proc/$pid" ] || { echo "no process $pid" >&2; exit 1; }
pane=$(tr '\0' '\n' <"$proc/$pid/environ" 2>/dev/null | sed -n 's/^ZELLIJ_PANE_ID=//p')
[ -n "$pane" ] || { echo "process $pid has no ZELLIJ_PANE_ID; refusing" >&2; exit 1; }
[ -S "$(fleet_sockdir)/$pid.sock" ] || { echo "process $pid is not a claude session (no $pid.sock in $(fleet_sockdir)); it may be a session's child, such as its burl-mcp server. Refusing: use the session's own pid." >&2; exit 1; }
[ "terminal_$pane" != "terminal_${ZELLIJ_PANE_ID:-}" ] || { echo "that is this pane; refusing" >&2; exit 1; }
echo "process $pid: $(tr '\0' ' ' <"$proc/$pid/cmdline"), pane terminal_$pane"
if [ "$end" != 1 ]; then
  echo "would run: kill $pid; wait for $proc/$pid to go; zellij action close-pane --pane-id terminal_$pane"
  echo "nothing was done: ending needs --end"
  exit 0
fi
kill "$pid"
for _ in $(seq 1 30); do [ -e "$proc/$pid" ] || break; sleep 1; done
[ -e "$proc/$pid" ] && { echo "process $pid still alive after 30 s; pane left open" >&2; exit 1; }
zellij action close-pane --pane-id "terminal_$pane"
echo "ended $pid and closed terminal_$pane"

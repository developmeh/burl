#!/usr/bin/env bash
# fleet-status.sh
#
# One table of every fleet session: name, tab, pane, state, model, bound note,
# burl-mcp servers against the installed one, and worktree.
#
# Grants: none. It only reads. It moves no focus and reads no pane's screen
# (no dump-screen, no write): the listing of panes, /proc, and two folders of
# files that the sessions publish themselves:
#   state   Claude Code's own sessions/<pid>.json (status: busy, idle, shell,
#           ...), as it writes it. A screen's footer can be read to the same
#           end (fleet-refresh.sh does, as a second look before it types) but
#           a pane read is a pane read; this one needs none.
#   model, note and worktree
#           the burl mod's seat file, burl-mod/seats/<pid>.json, the one the
#           fleet board (/burl-fleet) lists. It counts only while its procStart
#           equals the session file's, as the board's reader requires: a seat
#           file outlives its session and a /clear.
# The board lists these for every session on the machine inside Claude Code;
# this is the terminal form for the coordinator, and adds what the board does
# not hold: the pane and tab, and the MCP column (fleet-mcp.sh's reading).
#
# Environment: FLEET_SESSIONS_DIR (default ~/.claude/sessions),
# FLEET_SEATS_DIR (default ~/.claude/burl-mod/seats), FLEET_MCP_INSTALLED.
# Needs jq. Linux only (/proc).
# Exit: 0 shown, 1 cannot read (no /proc, no jq), 2 usage.
set -uo pipefail
[ $# = 0 ] || { echo "usage: fleet-status.sh   (no arguments; read-only)" >&2; exit 2; }
# shellcheck source=/dev/null
. "$(dirname "$0")/fleet-lib.sh"
fleet_need_proc fleet-status.sh || exit 1
command -v jq >/dev/null 2>&1 || { echo "fleet-status.sh needs jq to read the session files" >&2; exit 1; }

sessdir=${FLEET_SESSIONS_DIR:-$HOME/.claude/sessions}
seatdir=${FLEET_SEATS_DIR:-$HOME/.claude/burl-mod/seats}
installed=$(fleet_mcp_installed)
table=$(fleet_proc_table)
tab=$(printf '\t')
marked=$(fleet_mcp_marked)

printf '%-18s %-9s %-13s %-7s %-11s %-5s %-22s %s\n' SESSION TAB PANE STATE MODEL NOTE MCP WORKTREE
n=0
while IFS="$tab" read -r pane tabname title; do
  [ -n "$pane" ] || continue
  cpid=$(fleet_session_pid "${pane#terminal_}" "$table") || continue
  state="?"; model="-"; note="-"; wt="-"
  if [ -r "$sessdir/$cpid.json" ]; then
    state=$(jq -r '.status // "?"' "$sessdir/$cpid.json" 2>/dev/null) || state="?"
    sproc=$(jq -r '.procStart // empty' "$sessdir/$cpid.json" 2>/dev/null)
    if [ -r "$seatdir/$cpid.json" ] && [ -n "$sproc" ] && [ "$(jq -r '.procStart // empty' "$seatdir/$cpid.json" 2>/dev/null)" = "$sproc" ]; then
      model=$(jq -r '.model // "-"' "$seatdir/$cpid.json" | sed 's/^claude-//')
      note=$(jq -r '.binding.noteId // "-"' "$seatdir/$cpid.json")
      wt=$(jq -r '.worktree // "-"' "$seatdir/$cpid.json")
    fi
  fi
  # MCP: this pane's live servers (not the superseded ones) against the installed binary.
  live=0; stale=0; vers=""
  while IFS="$tab" read -r mpane _t _c _p exe _nb _st _kind role; do
    [ "$mpane" = "$pane" ] && [ "$role" != superseded ] || continue
    live=$((live + 1))
    if [ "$exe" != "$installed" ]; then
      stale=$((stale + 1)); v=$(fleet_mcp_version_of "$exe")
      case " $vers " in *" $v "*) ;; *) vers="$vers $v" ;; esac
    fi
  done <<ENDMARKED
$marked
ENDMARKED
  if [ "$live" = 0 ]; then mcp="none"
  elif [ "$stale" = 0 ]; then mcp="ok ($live)"
  else mcp="STALE $stale/$live${vers}"; fi
  printf '%-18s %-9s %-13s %-7s %-11s %-5s %-22s %s\n' "$title" "$tabname" "$pane" "$state" "$model" "$note" "$mcp" "$wt"
  n=$((n + 1))
done <<ENDPANES
$(fleet_panes)
ENDPANES
echo "$n session(s). State is Claude Code's own status; MCP, per fleet-mcp.sh (STALE a/b: a of b live servers are not the installed one)."
exit 0

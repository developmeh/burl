#!/usr/bin/env bash
# fleet-mcp.sh
#
# For every fleet session, its burl-mcp servers: which binary each is running,
# against the installed ~/.nix-profile/bin/burl-mcp, and each notebook's
# PRAGMA user_version. A server started before an upgrade keeps running the
# old binary, and when the notebook has since moved to a newer schema its
# writes are refused (seen 2026-11-20: 1.72.0 and 1.73.0 servers against a
# v34 file, for days). /clear does not restart MCP servers.
#
# Grants: none. It reads zellij's pane listing, /proc and the socket folder,
# and opens each notebook read-only with sqlite3. It never runs burl-mcp (a
# build of a different version opened on the live notebook migrates it, and
# the migration is one-way: the version is read off the binary's store path),
# never kills or restarts a server, and never types into a pane. For a stale
# server it prints the fix, which a person does:
#   /mcp -> the notebook's server -> Reconnect, in that session's pane.
#
# Environment: FLEET_MCP_INSTALLED (default ~/.nix-profile/bin/burl-mcp).
# Linux only (/proc); on macOS it says so and exits 1.
# Exit: 0 every live server current, 1 at least one stale (or no /proc), 2 usage.
set -uo pipefail
[ $# = 0 ] || { echo "usage: fleet-mcp.sh   (no arguments; read-only)" >&2; exit 2; }
# shellcheck source=/dev/null
. "$(dirname "$0")/fleet-lib.sh"
fleet_need_proc fleet-mcp.sh || exit 1

installed=$(fleet_mcp_installed)
iv=$(fleet_mcp_version_of "$installed"); [ -n "$iv" ] || iv="?"
echo "installed: $installed (version $iv)"

tab=$(printf '\t')
marked=$(fleet_mcp_marked)

stale=0; seen=0; old=0; fixes=""; nbs=""
printf '%-18s %-13s %-8s %-8s %-8s %s\n' SESSION PANE CLAUDE MCP VERSION NOTEBOOK
while IFS="$tab" read -r pane title cpid p exe nb _st _kind role; do
  [ -n "$pane" ] || continue
  v=$(fleet_mcp_version_of "$exe"); [ -n "$v" ] || v="?"
  flag=""
  if [ "$role" = superseded ]; then
    flag="  SUPERSEDED (older server left by a Reconnect)"; old=$((old + 1))
  else
    seen=$((seen + 1))
    if [ "$exe" != "$installed" ]; then
      flag="  STALE (installed is $iv)"; stale=$((stale + 1))
      if [ "$role" = mod ]; then
        flag="  STALE MOD SERVER (installed is $iv)"
        fixes="$fixes  $title ($pane): /mcp -> plugin:burl:notebook, the mod's own server (a burl-burl Reconnect does not touch it) -> Reconnect
"
      else
        fixes="$fixes  $title ($pane): /mcp -> the server for $nb -> Reconnect
"
      fi
    elif [ "$role" = mod ]; then
      flag="  (the burl mod's notebook server)"
    fi
  fi
  printf '%-18s %-13s %-8s %-8s %-8s %s%s\n' "$title" "$pane" "$cpid" "$p" "$v" "$nb" "$flag"
  case $nbs in *"|$nb|"*) ;; *) nbs="$nbs|$nb|" ;; esac
done <<ENDMARKED
$marked
ENDMARKED

echo "notebooks (PRAGMA user_version, read-only):"
rest=$nbs
while [ -n "$rest" ]; do
  nb=${rest#|}; nb=${nb%%|*}; rest=${rest#|"$nb"|}
  case $nb in *.burl) ;; *) continue ;; esac
  if command -v sqlite3 >/dev/null 2>&1 && [ -r "$nb" ]; then
    uv=$(sqlite3 -readonly "$nb" 'PRAGMA user_version' 2>/dev/null) || uv="unreadable"
  else uv="not read (no sqlite3, or unreadable)"; fi
  printf '  %s  v%s\n' "$nb" "$uv"
done
echo "$seen live burl-mcp server(s) in fleet sessions: $stale stale, $old superseded older duplicate(s) not counted"
if [ "$stale" -gt 0 ]; then
  echo "fix, by a person, per stale server (this script restarts nothing):"
  printf '%s' "$fixes"
  exit 1
fi
exit 0

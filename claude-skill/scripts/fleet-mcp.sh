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

proc=$(fleet_proc)
installed=$(fleet_resolve "${FLEET_MCP_INSTALLED:-$HOME/.nix-profile/bin/burl-mcp}")
# The store directory's name carries the version: .../<hash>-burl-mcp-<ver>/bin/burl-mcp
version_of() { printf '%s\n' "$1" | sed -n 's,.*/[a-z0-9]*-burl-mcp-\([^/]*\)/bin/burl-mcp$,\1,p'; }
iv=$(version_of "$installed"); [ -n "$iv" ] || iv="?"
echo "installed: $installed (version $iv)"

table=$(fleet_proc_table)
tab=$(printf '\t')
# Every burl-mcp child of a session, one tab-separated row each: pane, title,
# claude pid, server pid, binary, notebook, start time (/proc stat field 22:
# never a /proc directory's mtime, which is not when the process started), and
# its kind: "mod" when BURL_MOD_NOTEBOOK is in its environment (the burl mod's
# own notebook server, started by bin/burl-notebook), else "srv". The kind
# comes from the environment and never from the path or argv: a mod server can
# run ~/.nix-profile/bin/burl-mcp with exactly a burl-burl server's argv.
rows=""
while IFS="$tab" read -r pane _tab title; do
  [ -n "$pane" ] || continue
  num=${pane#terminal_}
  cpid=$(fleet_session_pid "$num" "$table") || continue
  while read -r p z; do
    [ "$z" = "$num" ] || continue
    exe=$(readlink "$proc/$p/exe" 2>/dev/null) || continue
    case $exe in */bin/burl-mcp*) ;; *) continue ;; esac
    nb=$(tr '\0' '\n' <"$proc/$p/cmdline" 2>/dev/null | sed -n 2p)
    st=$(sed 's/.*) //' "$proc/$p/stat" 2>/dev/null | cut -d' ' -f20)
    kind=srv
    [ "$({ tr '\0' '\n' <"$proc/$p/environ" | grep -c '^BURL_MOD_NOTEBOOK='; } 2>/dev/null)" -gt 0 ] && kind=mod
    rows="$rows$pane$tab$title$tab$cpid$tab$p$tab$exe$tab$nb$tab${st:-0}$tab$kind
"
  done <<ENDTABLE
$table
ENDTABLE
done <<ENDPANES
$(fleet_panes)
ENDPANES

# A Reconnect leaves the old server running beside the new one (measured
# 2026-11-20: several burl.burl servers under one session, started days apart,
# all children of the one claude). The newest of a session's servers for a
# notebook is taken as the live one. That is an inference from start times,
# not a read of which one the session talks to; the older ones are listed as
# SUPERSEDED and are not counted as a server to reconnect. A mod server is
# never in that contest: it is compared with nothing and never superseded.
marked=$(printf '%s' "$rows" | awk -F'\t' '
  { r[NR] = $0; if ($8 == "mod") next; k = $1 "|" $6; if (!(k in m) || $7 + 0 > m[k] + 0) m[k] = $7 }
  END { for (i = 1; i <= NR; i++) { split(r[i], f, "\t"); k = f[1] "|" f[6]
        role = (f[8] == "mod") ? "mod" : ((f[7] + 0 == m[k] + 0) ? "live" : "superseded")
        print r[i] "\t" role } }')

stale=0; seen=0; old=0; fixes=""; nbs=""
printf '%-18s %-13s %-8s %-8s %-8s %s\n' SESSION PANE CLAUDE MCP VERSION NOTEBOOK
while IFS="$tab" read -r pane title cpid p exe nb _st _kind role; do
  [ -n "$pane" ] || continue
  v=$(version_of "$exe"); [ -n "$v" ] || v="?"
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

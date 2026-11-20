# shellcheck shell=bash
# fleet-lib.sh -- shared lookups for the fleet-*.sh helpers. Sourced, never run.
#
# Every function here only READS: zellij's listings, /proc and the messaging
# socket folder. Nothing in this file types into a pane, closes one, or
# signals a process; the helpers that do declare a grant of their own.
#
# Stand-ins for burl's own checks (the checks stub zellij on PATH and point
# these at a fake tree, so a harness never reaches a real pane):
#   BURL_PROC_DIR     /proc
#   FLEET_SOCK_DIR    where sessions' <pid>.sock sockets live
#                     (default /run/user/<uid>/cc-socks)

fleet_proc() { printf '%s' "${BURL_PROC_DIR:-/proc}"; }
fleet_sockdir() { printf '%s' "${FLEET_SOCK_DIR:-/run/user/$(id -u)/cc-socks}"; }

# fleet_need_proc <script>: these helpers read /proc; macOS has none.
fleet_need_proc() {
  [ -d "$(fleet_proc)/self" ] && return 0
  echo "$1 reads sessions from /proc, which this system does not have." >&2
  return 1
}

# fleet_panes: one line per terminal pane, "<pane id>\t<tab name>\t<title>".
# The tab's name may hold spaces ("Tab #1"), so the pane id is found by its
# shape and not by its column.
fleet_panes() {
  zellij action list-panes --tab | awk '
    NR > 1 {
      for (i = 3; i <= NF; i++) if ($i ~ /^terminal_[0-9]+$/ && $(i + 1) == "terminal") break
      if (i > NF) next
      tab = $3; for (j = 4; j < i; j++) tab = tab " " $j
      title = $(i + 2); for (j = i + 3; j <= NF; j++) title = title " " $j
      printf "%s\t%s\t%s\n", $i, tab, title
    }'
}

# fleet_pane_of <name-or-id>: prints terminal_<n>. An id is `terminal_<digits>`
# (taken unchecked), or bare digits when NO pane carries that title: a pane
# titled "554" is found by its title, never read as pane 554. Anything else is
# a name, which must match exactly one pane's title; zero or several refuse,
# naming what was found.
fleet_pane_of() {
  local want=$1 hits n
  case $want in
    terminal_*[!0-9]* | terminal_) ;;
    terminal_[0-9]*) printf '%s\n' "$want"; return 0 ;;
    *[!0-9]* | '') ;;
    *)
      if ! fleet_panes | awk -F'\t' -v w="$want" '$3 == w { f = 1 } END { exit !f }'; then
        printf 'terminal_%s\n' "$want"; return 0
      fi ;;
  esac
  hits=$(fleet_panes | awk -F'\t' -v w="$want" '$3 == w { print $1 "  (tab " $2 ")" }')
  n=$(printf '%s' "$hits" | grep -c .)
  if [ "$n" = 0 ]; then
    echo "no pane is titled '$want'. Titles now:" >&2
    fleet_panes | awk -F'\t' '{ printf "  %s  %s\n", $1, $3 }' >&2
    return 1
  fi
  if [ "$n" != 1 ]; then
    echo "$n panes are titled '$want'; refusing to pick one:" >&2
    printf '%s\n' "$hits" | sed 's/^/  /' >&2
    return 1
  fi
  printf '%s\n' "${hits%%  (*}"
}

# fleet_proc_table: "<pid> <pane number>" for every process whose environment
# carries ZELLIJ_PANE_ID. A session's children inherit it, which is how its
# burl-mcp servers are found.
fleet_proc_table() {
  local d p z
  d=$(fleet_proc)
  for p in "$d"/[0-9]*; do
    # The open fails in the shell, not in tr, for another user's process: the
    # braces keep that message out of the listing.
    z=$({ tr '\0' '\n' <"$p/environ" | sed -n 's/^ZELLIJ_PANE_ID=//p'; } 2>/dev/null)
    [ -n "$z" ] && printf '%s %s\n' "${p##*/}" "$z"
  done
}

# fleet_session_pid <pane id> <proc table>: the pid in that pane whose
# messaging socket exists, which is the claude process: the socket is named
# for it. Prints nothing and returns 1 when the pane runs no session.
fleet_session_pid() {
  local pane=${1#terminal_} p z sd
  sd=$(fleet_sockdir)
  while read -r p z; do
    if [ "$z" = "$pane" ] && [ -S "$sd/$p.sock" ]; then echo "$p"; return 0; fi
  done <<ENDTABLE
$2
ENDTABLE
  return 1
}

# fleet_resolve <path>: follows symlinks with plain readlink (no -f, which
# BSD's lacks), printing the final path.
fleet_resolve() {
  local p=$1 t
  while [ -L "$p" ]; do
    t=$(readlink "$p")
    case $t in /*) p=$t ;; *) p=$(dirname "$p")/$t ;; esac
  done
  printf '%s\n' "$p"
}

# fleet_screen_state <pane id>: "busy", "idle" or "unknown", read off the
# pane's screen (zellij action dump-screen --pane-id: read-only, no focus
# move). Measured 2026-11-20 on five live panes: the footer line (the last
# non-empty line) carries "esc to interrupt" while a turn is running, and the
# mode line ("⏵⏵ auto mode on ...") without it when idle. A screen with
# neither marker is "unknown", and callers refuse rather than guess: a Claude
# Code version that words the footer differently must not read as idle.
fleet_screen_state() {
  local foot
  foot=$(zellij action dump-screen --pane-id "terminal_${1#terminal_}" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -2)
  case $foot in
    *"esc to interrupt"*) echo busy ;;
    *"⏵⏵"*) echo idle ;;
    *) echo unknown ;;
  esac
}

# fleet_socket_of <pane id>: the messaging socket of the session in that pane
# (named for the claude pid), or nothing. Sets nothing, reads only.
fleet_socket_of() {
  local pid
  pid=$(fleet_session_pid "$1" "$(fleet_proc_table)") || return 1
  printf '%s/%s.sock\n' "$(fleet_sockdir)" "$pid"
}

# fleet_cc_send: the socket tool, from FLEET_CC_SEND, PATH, or cc-uds's bin.
fleet_cc_send() {
  if [ -n "${FLEET_CC_SEND:-}" ]; then printf '%s\n' "$FLEET_CC_SEND"; return 0; fi
  command -v cc-send 2>/dev/null && return 0
  [ -x "$HOME/repos/cc-uds/bin/cc-send" ] && { printf '%s\n' "$HOME/repos/cc-uds/bin/cc-send"; return 0; }
  return 1
}

# fleet_mcp_installed: the installed burl-mcp's resolved path.
fleet_mcp_installed() { fleet_resolve "${FLEET_MCP_INSTALLED:-$HOME/.nix-profile/bin/burl-mcp}"; }
# fleet_mcp_version_of <path>: the store directory's name carries the version:
# .../<hash>-burl-mcp-<ver>/bin/burl-mcp. Nothing is executed to learn it.
fleet_mcp_version_of() { printf '%s\n' "$1" | sed -n 's,.*/[a-z0-9]*-burl-mcp-\([^/]*\)/bin/burl-mcp$,\1,p'; }

# fleet_mcp_marked: every burl-mcp child of every fleet session, one
# tab-separated row each: pane, title, claude pid, server pid, binary,
# notebook, start time, kind, role.
fleet_mcp_marked() {
  local proc table tab rows marked pane _tab title num cpid p z exe nb st kind
  proc=$(fleet_proc); table=$(fleet_proc_table); tab=$(printf '\t')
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
  printf '%s\n' "$marked"
}

# fleet_session_status <claude pid>: Claude Code's own status for that session
# (busy, idle, shell, ...) from sessions/<pid>.json, or nothing when the file
# or jq is missing. Read-only; no pane is touched.
fleet_session_status() {
  command -v jq >/dev/null 2>&1 || return 1
  [ -r "${FLEET_SESSIONS_DIR:-$HOME/.claude/sessions}/$1.json" ] || return 1
  jq -r '.status // empty' "${FLEET_SESSIONS_DIR:-$HOME/.claude/sessions}/$1.json" 2>/dev/null
}

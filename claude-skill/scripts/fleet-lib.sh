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

# fleet_pane_of <name-or-id>: prints terminal_<n>. A pane id passes through
# unchecked, as zpane.sh has always taken it. A name must match exactly one
# pane's title; zero or several refuse, naming what was found.
fleet_pane_of() {
  local want=$1 hits n
  case $want in
    terminal_[0-9]* | [0-9]*) printf 'terminal_%s\n' "${want#terminal_}"; return 0 ;;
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

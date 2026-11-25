#!/usr/bin/env bash
# fleet-launch.sh (lane|support|reviewer) <session-name> [--dry-run]
#
# Starts a fresh Claude Code session in its own zellij pane, without moving
# the owner's focus, laid out the way the fleet runs (zellij 0.45 or later):
#
#   support            tab 1 (tab id 0), beside the coordinator
#   lane, reviewer     two per tab, in tabs named lanes-<n>; a full last tab
#                      gets a new lanes-<n+1>, and the shell pane zellij opens
#                      in a new tab is closed after the launch
#
# Run it from the coordinator's pane. The child gets `env -u` for every
# CLAUDE* variable in this environment, so it does not inherit the
# coordinator's session id or messaging socket, and it starts with the burl
# mod and the notebook's MCP server name.
#
# Environment:
#   FLEET_CWD          where the session starts (default: the current folder).
#                      Launch from the MAIN checkout: Claude Code keys project
#                      MCP servers by the starting folder, so a session started
#                      in a worktree does not load the notebook's server. A lane
#                      makes its own worktree and works there.
#   FLEET_MOD_DIR      the burl mod's folder (default: <skill>/assets/claude-mod,
#                      or else the mod bootstrap installs in <data>/burl)
#   BURL_MCP_SERVER    the notebook's MCP server name, as .mcp.json has it.
#                      Required: without it the mod looks for a notebook by
#                      itself, and a checkout holding several finds none.
#   BURL_OWNER         who the lanes wait on, as the mod shows it ("waiting on
#                      <owner> (N)"); passed on only when set, so the mod's own
#                      default, "you", applies otherwise
#   FLEET_CLAUDE_ARGS  extra claude flags (default: --permission-mode auto)
#
# --dry-run prints the zellij commands and runs only the read-only listings.
set -uo pipefail

kind=${1:-}; name=${2:-}; dry=${3:-}
case $kind in lane | support | reviewer) ;; *) echo "usage: fleet-launch.sh (lane|support|reviewer) <name> [--dry-run]" >&2; exit 2 ;; esac
[ -n "$name" ] || { echo "a session name is required, e.g. lane-search" >&2; exit 2; }
[ -n "${ZELLIJ:-}${ZELLIJ_PANE_ID:-}" ] || { echo "not inside zellij" >&2; exit 2; }
server=${BURL_MCP_SERVER:-}
# Blank counts as unset: the mod trims the value, and "   " leaves nothing.
[ -n "${server//[[:space:]]/}" ] || { echo "BURL_MCP_SERVER is not set: export the notebook's server name from .mcp.json, e.g. BURL_MCP_SERVER=myproject-burl" >&2; exit 2; }

here=$(cd "$(dirname "$0")/.." && pwd)
cwd=${FLEET_CWD:-$PWD}
# The mod: FLEET_MOD_DIR, then the packaged skill's own copy, then the one
# bootstrap installs, in the data folder bootstrap uses. A clone of burl
# and the copy of this script in ~/.claude have no assets/, so they take
# bootstrap's. A folder counts only if it holds the mod's manifest.
if [ -n "${XDG_DATA_HOME:-}" ]; then data=$XDG_DATA_HOME
elif [ "$(uname -s)" = Darwin ]; then data="${HOME:-}/Library/Application Support"
else data=${HOME:-}/.local/share; fi
mod=""
# A FLEET_MOD_DIR that is set was chosen on purpose, so one with no mod in it
# is a typo to name, not a miss to step past: falling through would launch the
# lane on a mod nobody picked.
if [ -n "${FLEET_MOD_DIR:-}" ] && [ ! -f "$FLEET_MOD_DIR/.claude-plugin/plugin.json" ]; then
  echo "FLEET_MOD_DIR $FLEET_MOD_DIR holds no .claude-plugin/plugin.json: fix the folder, or unset FLEET_MOD_DIR to use the skill's or bootstrap's mod" >&2
  exit 2
fi
for m in "${FLEET_MOD_DIR:-}" "$here/assets/claude-mod" "$data/burl/claude-mod"; do
  if [ -n "$m" ] && [ -f "$m/.claude-plugin/plugin.json" ]; then mod=$m; break; fi
done
[ -n "$mod" ] || { echo "no burl mod in FLEET_MOD_DIR (${FLEET_MOD_DIR:-unset}), $here/assets/claude-mod or $data/burl/claude-mod: run bootstrap.sh --install, or set FLEET_MOD_DIR" >&2; exit 2; }
owner_args=(); [ -n "${BURL_OWNER:-}" ] && owner_args=(BURL_OWNER="$BURL_OWNER")
read -ra extra <<<"${FLEET_CLAUDE_ARGS:---permission-mode auto}"
me="terminal_${ZELLIJ_PANE_ID:?}"

run() {
  if [ "$dry" = --dry-run ]; then printf 'would run:'; printf ' %q' "$@"; echo; else "$@"; fi
}

# Every CLAUDE* name in this environment, as env -u arguments.
unset_args=()
while IFS= read -r v; do unset_args+=(-u "$v"); done < <(env | sed -n 's/^\(CLAUDE[A-Za-z0-9_]*\)=.*/\1/p' | sort -u)

panes_in() { zellij action list-panes --tab | awk -v t="$1" 'NR>1 && $1==t && $5=="terminal" {print $4}'; }

new_shell=""
if [ "$kind" = support ]; then
  tab=0
else
  # The last lanes-<n> tab, and how many panes it holds.
  read -r tab tabname < <(zellij action list-tabs | awk 'NR>1 && $3 ~ /^lanes-[0-9]+$/ {id=$1; nm=$3} END {print id, nm}')
  if [ -z "$tab" ] || [ "$(panes_in "$tab" | wc -l)" -ge 2 ]; then
    n=$(( ${tabname#lanes-} + 1 )); [ -z "$tab" ] && n=1
    run zellij action new-tab --no-focus -n "lanes-$n" --cwd "$cwd"
    if [ "$dry" = --dry-run ]; then
      tab="<new tab lanes-$n>"
    else
      tab=$(zellij action list-tabs | awk -v nm="lanes-$n" 'NR>1 && $3==nm {print $1}' | tail -1)
      new_shell=$(panes_in "$tab" | head -1)
    fi
  fi
fi

# ${a[@]+"${a[@]}"} for an array that may be empty: bash 3.2, macOS's
# /bin/bash, stops on "${a[@]}" of an empty array under set -u.
run zellij action new-pane --tab-id "$tab" --no-focus -n "$name" --cwd "$cwd" -- \
  env ${unset_args[@]+"${unset_args[@]}"} BURL_MCP_SERVER="$server" ${owner_args[@]+"${owner_args[@]}"} \
  claude -n "$name" ${extra[@]+"${extra[@]}"} --plugin-dir "$mod"

# A new tab opens with a default shell pane; close it once the session is in.
if [ -n "$new_shell" ]; then
  sleep 1
  run zellij action close-pane --pane-id "$new_shell"
fi

# --no-focus has still moved focus in some launches: put it back.
if [ "$dry" != --dry-run ]; then
  sleep 1
  [ "$(zellij action list-clients | awk 'NR==2{print $2}')" = "$me" ] || zellij action focus-pane-id "$me"
fi
echo "launched $name in tab $tab; brief it once its socket appears (see steps/04-dispatch-a-lane.md)"

#!/usr/bin/env bash
# bootstrap.sh [--check | --install] [--project <dir>] [--notebook <name>.burl]
#
# Sets a machine up for the fleet, from nothing. It is idempotent: each step
# says "ok" for what is already there and only acts on what is missing.
#
#   --check    (the default) report what is installed and what is missing;
#              change nothing
#   --install  install what is missing:
#                1. burl (burl-mcp, burl-backend, burl-ui) into the nix profile,
#                   from BURL_FLAKE
#                2. zellij, jq and sqlite into the nix profile, if absent
#                3. the fleet scripts into FLEET_BIN (default ~/.claude), which
#                   is where the SOP and the mod's fleet board expect them
#                4. the burl mod into $XDG_DATA_HOME/burl/claude-mod: with
#                   BURL_FLAKE set, by that flake's publish_mod, otherwise
#                   copied from the skill
#                5. with --project: the starter notebook into the project
#                   (never over an existing file), its guidance accepted, and
#                   an MCP server named BURL_MCP_SERVER registered for the
#                   project in .mcp.json
#
# It never installs nix or Claude Code itself; it says how when they are
# missing. It never pushes, and never touches an existing notebook.
#
# Environment:
#   BURL_FLAKE       the flake that builds burl, e.g.
#                    git+https://<host>/<owner>/burl or a local checkout path.
#                    Required for step 1, and used by step 4 when set.
#   FLEET_BIN        where the fleet scripts go (default ~/.claude)
#   BURL_MCP_SERVER  the notebook's MCP server name (default burl)
set -uo pipefail

mode=check project="" notebook=""
while [ $# -gt 0 ]; do
  case $1 in
    --check) mode=check ;;
    --install) mode=install ;;
    --project) project=$2; shift ;;
    --notebook) notebook=$2; shift ;;
    -h | --help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# The project is checked before anything is installed, so a mistyped one
# changes nothing. A leading ~/ that arrived quoted ("~/proj") is expanded
# as the shell would have, and the result is absolute, because .mcp.json
# names the notebook and is read from wherever a session starts.
if [ -n "$project" ]; then
  case $project in \~/*) project=$HOME/${project#\~/} ;; esac
  [ -d "$project" ] || { echo "no folder $project" >&2; exit 1; }
  project=$(cd "$project" && pwd)
fi

skill=$(cd "$(dirname "$0")/.." && pwd)
bin=${FLEET_BIN:-$HOME/.claude}
data=${XDG_DATA_HOME:-$HOME/.local/share}
server=${BURL_MCP_SERVER:-burl}
missing=0

ok() { printf '  ok       %s\n' "$*"; }
miss() { printf '  MISSING  %s\n' "$*"; missing=$((missing + 1)); }
act() { printf '  doing    %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

echo "== prerequisites"
if have nix; then
  ok "nix ($(nix --version 2>/dev/null))"
  nix flake --help >/dev/null 2>&1 || miss "nix flakes: add 'experimental-features = nix-command flakes' to nix.conf"
else
  miss "nix: install it from https://nixos.org/download, then re-run"
fi
if have claude; then ok "claude ($(claude --version 2>/dev/null | head -1))"; else miss "Claude Code: see https://docs.claude.com/en/docs/claude-code"; fi
if have git; then ok "git"; else miss "git"; fi

echo "== tools (installable here)"
want_tools=()
if have zellij; then
  v=$(zellij --version | awk '{print $2}')
  case $v in 0.4[5-9]* | 0.[5-9]* | [1-9]*) ok "zellij $v" ;; *) miss "zellij $v is older than 0.45 (needs --tab-id and --no-focus)"; want_tools+=(nixpkgs#zellij) ;; esac
else
  miss "zellij"; want_tools+=(nixpkgs#zellij)
fi
if have jq; then ok "jq"; else miss "jq"; want_tools+=(nixpkgs#jq); fi
if have sqlite3; then ok "sqlite3"; else miss "sqlite3"; want_tools+=(nixpkgs#sqlite); fi
if [ "$mode" = install ] && [ ${#want_tools[@]} -gt 0 ] && have nix; then
  act "nix profile install ${want_tools[*]}"
  nix profile install "${want_tools[@]}"
fi

echo "== burl"
if have burl-mcp && have burl-backend; then
  ok "$(burl-mcp --version 2>/dev/null), $(burl-backend --version 2>/dev/null)"
else
  miss "burl-mcp / burl-backend"
  if [ "$mode" = install ]; then
    if [ -z "${BURL_FLAKE:-}" ]; then
      echo "  set BURL_FLAKE to burl's flake (a git+https URL or a checkout) and re-run" >&2
    else
      act "nix profile install $BURL_FLAKE#burl-mcp #burl-backend #burl-ui"
      nix profile install "$BURL_FLAKE#burl-mcp" "$BURL_FLAKE#burl-backend" "$BURL_FLAKE#burl-ui"
    fi
  fi
fi

echo "== fleet scripts in $bin"
for s in burl-buildslot.sh burl-heavyslot.sh burl-diskwatch.sh zpane.sh claude-usage-watch.sh fleet-launch.sh fleet-end.sh; do
  if [ -x "$bin/$s" ] && cmp -s "$bin/$s" "$skill/scripts/$s"; then
    ok "$s"
  elif [ "$mode" = install ]; then
    mkdir -p "$bin"
    if [ -e "$bin/$s" ]; then act "$s differs from the skill's copy; keeping yours, the skill's is $skill/scripts/$s"
    else act "install $s"; install -m 755 "$skill/scripts/$s" "$bin/$s"; fi
  elif [ -e "$bin/$s" ]; then
    ok "$s (yours differs from the skill's copy; kept)"
  else
    miss "$s"
  fi
done

echo "== burl mod in $data/burl/claude-mod"
if [ -f "$data/burl/claude-mod/.claude-plugin/plugin.json" ]; then
  ok "installed ($(jq -r .version "$data/burl/claude-mod/.claude-plugin/plugin.json" 2>/dev/null))"
elif [ "$mode" = install ] && [ -n "${BURL_FLAKE:-}" ]; then
  # publish_mod's own layout (a link to a versioned folder), so a later
  # `nix run <flake>#publish_mod` can replace it: it refuses a plain folder
  # it did not make.
  act "nix run $BURL_FLAKE#publish_mod"
  nix run "$BURL_FLAKE#publish_mod"
elif [ "$mode" = install ]; then
  act "copy the mod (set BURL_FLAKE to install it with publish_mod instead)"
  mkdir -p "$data/burl"
  cp -R "$skill/assets/claude-mod" "$data/burl/claude-mod"
else
  miss "the burl mod"
fi

if [ -n "$project" ]; then
  echo "== notebook for $project"
  case $notebook in
    /*) nb=$notebook ;;
    *) nb="$project/${notebook:-$(basename "$project").burl}" ;;
  esac
  if [ -e "$nb" ]; then
    ok "$nb exists; left as it is"
  elif [ "$mode" = install ]; then
    act "copy the starter notebook to $nb"
    cp "$skill/assets/starter.burl" "$nb"
    # Guidance is inert until a person on this machine accepts it: accept the
    # three starter texts, so guidance reads come back complete.
    ids=$(cat "$skill/assets/starter.burl.guidance-ids") || { echo "  no guidance id list in the skill" >&2; exit 1; }
    for id in $ids; do
      if burl-backend guidance "$nb" "$id" accept >/dev/null 2>&1; then ok "guidance on note $id accepted"; else miss "guidance on note $id NOT accepted"; fi
    done
  else
    miss "$nb"
  fi
  if [ -f "$project/.mcp.json" ] && jq -e --arg s "$server" '.mcpServers[$s]' "$project/.mcp.json" >/dev/null 2>&1; then
    ok "MCP server '$server' in $project/.mcp.json"
  elif [ "$mode" = install ]; then
    act "claude mcp add -s project $server -- burl-mcp $nb"
    (cd "$project" && claude mcp add -s project "$server" -- burl-mcp "$nb")
  else
    miss "MCP server '$server' for the project"
  fi
fi

echo
if [ "$mode" = check ]; then
  [ "$missing" -eq 0 ] && echo "all present" || echo "$missing missing; run with --install (and BURL_FLAKE set) to add what can be added here"
else
  echo "done. Start the coordinator inside zellij with:"
  echo "  BURL_MCP_SERVER=$server BURL_OWNER=<your name> claude -n <project>-coordinator --plugin-dir $data/burl/claude-mod"
  echo "(BURL_OWNER is optional: who the fleet waits on; without it the mod says \"you\".)"
  echo "then read steps/01-coordinator.md."
fi
[ "$missing" -eq 0 ] || [ "$mode" = install ]

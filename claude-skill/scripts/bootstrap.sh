#!/usr/bin/env bash
# bootstrap.sh [--check | --install | --install-skill] [--project <dir>] [--notebook <name>.burl]
#
# Sets a machine up for the fleet, from nothing. It is idempotent: each step
# says "ok" for what is already there and only acts on what is missing.
#
#   --check          (the default) report what is installed and what is
#                    missing, with the line that installs each missing piece
#                    on this platform; change nothing
#   --install        install what this script can install:
#                      1. with nix: zellij, jq and sqlite into the nix
#                         profile, and with BURL_FLAKE set, burl too
#                      2. the fleet scripts into FLEET_BIN (default ~/.claude),
#                         which is where the SOP and the mod's fleet board
#                         expect them
#                      3. the burl mod into <data>/burl/claude-mod: with
#                         BURL_FLAKE set, by that flake's publish_mod,
#                         otherwise copied
#                      4. with --project: the starter notebook into the
#                         project (never over an existing file), with a
#                         line saying its guidance waits for the owner to
#                         accept it in burl, and an MCP server named
#                         BURL_MCP_SERVER registered for the project in
#                         .mcp.json
#   --install-skill  --install, and the skill itself into
#                    <data>/burl/claude-skill, linked from
#                    <claude config>/skills/burl-fleet, the layout burl's
#                    `publish_skill` uses, so either can replace the other
#
# <data> is $XDG_DATA_HOME, or ~/Library/Application Support on macOS and
# ~/.local/share elsewhere: where publish_mod and publish_skill put things.
#
# Run from a clone of burl's repository, it takes the mod from the clone's
# claude-mod/ and builds the starter notebook with make-starter.sh and the
# installed burl. Run from an installed skill, it takes both from assets/.
#
# Nothing is installed while anything it cannot install itself is missing:
# it prints the line that installs each, and installs nothing. It never runs
# a package manager other than nix, never installs nix or Claude Code, never
# pushes, and never touches an existing notebook.
#
# Environment:
#   BURL_FLAKE       the flake that builds burl, e.g.
#                    'git+https://git.sr.ht/~ninjapanzer/burl' or a checkout.
#                    Only used when nix is installed.
#   FLEET_BIN        where the fleet scripts go (default ~/.claude)
#   BURL_MCP_SERVER  the notebook's MCP server name (default burl)
#   BURL_OS_RELEASE  stands in for /etc/os-release, for burl's own checks
set -uo pipefail

mode=check project="" notebook="" with_skill=0
while [ $# -gt 0 ]; do
  case $1 in
    --check) mode=check ;;
    --install) mode=install ;;
    --install-skill) mode=install; with_skill=1 ;;
    --project) project=$2; shift ;;
    --notebook) notebook=$2; shift ;;
    -h | --help) sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
server=${BURL_MCP_SERVER:-burl}

# The platform, for the install lines: macos, debian, fedora, arch, or
# linux for any other distribution.
case $(uname -s) in
  Darwin) platform=macos ;;
  *)
    platform=linux
    distro=$(sed -n 's/^ID=//p; s/^ID_LIKE=//p' "${BURL_OS_RELEASE:-/etc/os-release}" 2>/dev/null | tr -d '"' | tr '\n' ' ')
    case " $distro " in
      *" debian "* | *" ubuntu "*) platform=debian ;;
      *" fedora "* | *" rhel "*) platform=fedora ;;
      *" arch "*) platform=arch ;;
    esac
    ;;
esac
case $(uname -m) in arm64 | aarch64) cpu=aarch64 ;; *) cpu=x86_64 ;; esac

if [ -n "${XDG_DATA_HOME:-}" ]; then
  data=$XDG_DATA_HOME
elif [ "$platform" = macos ]; then
  data="$HOME/Library/Application Support"
else
  data=$HOME/.local/share
fi

# Where the mod and the starter come from: an installed skill carries
# both in assets/; a clone has the mod beside the skill and no starter,
# which is then built with the installed burl.
if [ -d "$skill/assets/claude-mod" ]; then
  mod_src=$skill/assets/claude-mod
elif [ -f "$skill/../claude-mod/.claude-plugin/plugin.json" ]; then
  mod_src=$(cd "$skill/../claude-mod" && pwd)
else
  mod_src=""
fi
starter_src=""
[ -f "$skill/assets/starter.burl" ] && starter_src=$skill/assets/starter.burl

missing=0 # everything not there, including what this script installs
blocked=0 # what this script cannot install: --install then installs nothing

ok() { printf '  ok       %s\n' "$*"; }
miss() { printf '  MISSING  %s\n' "$*"; missing=$((missing + 1)); }
# block <what> <install command...>: missing, and only the person can
# install it. <what> is the sentence; each command is printed on its own
# line, where it pastes as it stands.
block() {
  miss "$1"; shift
  local l
  for l in "$@"; do printf '             %s\n' "$l"; done
  blocked=$((blocked + 1))
}
act() { printf '  doing    %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

# burl's releases are built for x86_64 Linux and ARM macOS only.
burl_binary=0
case $platform:$cpu in macos:aarch64 | debian:x86_64 | fedora:x86_64 | arch:x86_64 | linux:x86_64) burl_binary=1 ;; esac
case $platform in macos) machine="$cpu macOS" ;; *) machine="$cpu Linux" ;; esac

# The commands that install one piece on this platform, one per line, each
# pasting into bash and zsh alike. Anything that is not a command goes in
# install_note.
install_line() {
  case $1:$platform in
    claude:macos) echo "brew install --cask claude-code" ;;
    claude:*) echo "curl -fsSL https://claude.ai/install.sh | bash" ;;
    git:macos) echo "xcode-select --install" ;;
    jq:macos) echo "brew install jq" ;;
    zellij:macos) echo "brew install zellij" ;;
    zellij:arch) echo "sudo pacman -S zellij" ;;
    zellij:*) echo "mkdir -p ~/.local/bin && curl -fsSL https://github.com/zellij-org/zellij/releases/latest/download/zellij-$cpu-unknown-linux-musl.tar.gz | tar -xz -C ~/.local/bin" ;;
    sqlite3:macos) echo "brew install sqlite" ;;
    sqlite3:fedora | sqlite3:arch) set -- sqlite ;;
    flock:macos) echo "brew install flock" ;;
    flock:*) set -- util-linux ;;
    burl:*)
      if [ "$burl_binary" = 0 ]; then
        echo "nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-mcp' 'git+https://git.sr.ht/~ninjapanzer/burl#burl-backend'"
      elif [ "$platform" = macos ]; then
        echo "/Applications/burl.app/Contents/MacOS/install-cli"
      else
        echo "curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh"
      fi
      ;;
  esac
  case $1:$platform in
    *:macos | claude:* | zellij:* | burl:*) ;;
    *:debian) echo "sudo apt install $1" ;;
    *:fedora) echo "sudo dnf install $1" ;;
    *:arch) echo "sudo pacman -S $1" ;;
  esac
}

# The sentence that goes with a piece's commands on this platform, or
# nothing.
install_note() {
  case $1:$platform in
    burl:*) if [ "$burl_binary" = 0 ]; then echo "burl ships no binary for $machine; install it with nix (https://nixos.org/download)"
            elif [ "$platform" = macos ]; then echo "download the burl macos-arm64 zip from https://git.sr.ht/~ninjapanzer/burl/refs and move burl.app to /Applications, then run"; fi ;;
    claude:* | zellij:*) ;;
    *:linux) echo "install it with the distribution's package manager" ;;
  esac
}

# person <piece> <what>: blocked, with this platform's sentence and commands.
person() {
  local note l lines=()
  note=$(install_note "$1")
  while IFS= read -r l; do [ -n "$l" ] && lines+=("$l"); done <<<"$(install_line "$1")"
  block "$2${note:+: $note}" ${lines[@]+"${lines[@]}"}
}

echo "== prerequisites ($platform)"
use_nix=0
if have nix; then
  if nix flake --help >/dev/null 2>&1; then
    use_nix=1
    ok "nix ($(nix --version 2>/dev/null)), used for the tools below"
  else
    ok "nix without flakes, not used (add 'experimental-features = nix-command flakes' to nix.conf to use it)"
  fi
else
  ok "nix not installed, and not needed"
fi
if have claude; then ok "claude ($(claude --version 2>/dev/null | head -1))"; else person claude "Claude Code"; fi
if have git; then ok "git"; else person git git; fi

echo "== tools"
want_tools=()
# need <name> <nixpkgs attribute> <why>: missing, and installed through nix
# when there is nix, or blocked with its install line when not.
need() {
  if [ "$use_nix" = 1 ]; then miss "$1 $3 (nix will install it)"; want_tools+=("nixpkgs#$2")
  else person "$1" "$1${3:+ $3}"; fi
}
if have zellij; then
  v=$(zellij --version | awk '{print $2}')
  case $v in 0.4[5-9]* | 0.[5-9]* | [1-9]*) ok "zellij $v" ;; *) need zellij zellij "$v is older than 0.45 (needs --tab-id and --no-focus)" ;; esac
else
  need zellij zellij ""
fi
if have jq; then ok "jq"; else need jq jq ""; fi
if have sqlite3; then ok "sqlite3"; else need sqlite3 sqlite ""; fi
if have flock; then ok "flock"; else person flock "flock (the build and heavy-job slots)"; fi

echo "== burl"
if have burl-mcp && have burl-backend; then
  ok "$(burl-mcp --version 2>/dev/null), $(burl-backend --version 2>/dev/null)"
  # From a clone, the mod and the starter are the clone's: say so when the
  # clone is not the burl that will serve them.
  if [ -f "$skill/../VERSION" ] && [ -z "$starter_src" ]; then
    cv=$(cat "$skill/../VERSION")
    case " $(burl-mcp --version 2>/dev/null) " in
      *" $cv "*) ;;
      *) printf '  note     this clone is burl %s; to match the installed burl, clone at its tag (git clone --branch v<version> ...)\n' "$cv" ;;
    esac
  fi
elif [ "$use_nix" = 1 ] && [ -n "${BURL_FLAKE:-}" ]; then
  miss "burl-mcp / burl-backend (nix will install them from $BURL_FLAKE)"
else
  person burl "burl-mcp / burl-backend"
fi

echo "== fleet scripts in $bin"
for s in burl-buildslot.sh burl-heavyslot.sh burl-diskwatch.sh zpane.sh claude-usage-watch.sh fleet-launch.sh fleet-end.sh fleet-lib.sh fleet-pane.sh fleet-mcp.sh fleet-brief.sh fleet-refresh.sh fleet-status.sh; do
  if [ -x "$bin/$s" ] && cmp -s "$bin/$s" "$skill/scripts/$s"; then ok "$s"
  elif [ -e "$bin/$s" ]; then ok "$s (yours differs from the skill's copy; kept)"
  else miss "$s"; fi
done

echo "== burl mod in $data/burl/claude-mod"
if [ -f "$data/burl/claude-mod/.claude-plugin/plugin.json" ]; then
  ok "installed ($(jq -r .version "$data/burl/claude-mod/.claude-plugin/plugin.json" 2>/dev/null))"
  mod_there=1
else
  miss "the burl mod"
  mod_there=0
fi
# A mod to copy is needed unless publish_mod installs it.
if [ -z "$mod_src" ] && { [ "$with_skill" = 1 ] || { [ "$mod_there" = 0 ] && ! { [ "$use_nix" = 1 ] && [ -n "${BURL_FLAKE:-}" ]; }; }; }; then
  block "a mod to copy: no assets/claude-mod in this skill and no claude-mod/ beside it; run this from an installed skill, or from a clone of https://git.sr.ht/~ninjapanzer/burl"
fi

# The skill's two places, refused as publish_skill refuses them: a folder
# or a link that is not this layout's is someone else's.
skill_dest=$data/burl/claude-skill
skill_link=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/burl-fleet
if [ "$with_skill" = 1 ]; then
  echo "== the skill in $skill_dest"
  # Installing replaces the folder this script would be running from.
  installed=$(cd "$data/burl" 2>/dev/null && pwd -P)
  if [ -n "$installed" ]; then
    case $(cd "$skill" && pwd -P)/ in
      "$installed"/*) block "this is the installed skill; run --install-skill from a clone of https://git.sr.ht/~ninjapanzer/burl instead" ;;
    esac
  fi
  # A link is this layout's only when it names a .claude-skill-* sibling.
  foreign=0
  if [ -L "$skill_dest" ]; then
    case $(readlink "$skill_dest") in */*) foreign=1 ;; .claude-skill-*) ;; *) foreign=1 ;; esac
  elif [ -e "$skill_dest" ]; then
    foreign=1
  fi
  [ "$foreign" = 0 ] || block "$skill_dest was not made by this layout; move it away, then run again"
  if { [ -e "$skill_link" ] || [ -L "$skill_link" ]; } && [ "$(readlink "$skill_link")" != "$skill_dest" ]; then
    block "$skill_link is not a link to $skill_dest; move it away, then run again"
  fi
fi

if [ -n "$project" ]; then
  echo "== notebook for $project"
  case $notebook in
    /*) nb=$notebook ;;
    *) nb="$project/${notebook:-$(basename "$project").burl}" ;;
  esac
  if [ -e "$nb" ]; then ok "$nb exists; left as it is"; else miss "$nb"; fi
  if [ -f "$project/.mcp.json" ] && jq -e --arg s "$server" '.mcpServers[$s]' "$project/.mcp.json" >/dev/null 2>&1; then
    ok "MCP server '$server' in $project/.mcp.json"
    mcp_there=1
  else
    miss "MCP server '$server' for the project"
    mcp_there=0
  fi
fi

echo
if [ "$mode" = check ]; then
  if [ "$missing" -eq 0 ]; then echo "all present"
  elif [ "$blocked" -gt 0 ]; then echo "$missing missing. Install the $blocked marked with a line above, then run with --install for the rest."
  else echo "$missing missing; run with --install to add them"; fi
  [ "$missing" -eq 0 ]
  exit
fi
if [ "$blocked" -gt 0 ]; then
  echo "Nothing was installed: $blocked missing above can only be installed by you, with the line under each. Then run this again."
  exit 1
fi

echo "== installing"
if [ ${#want_tools[@]} -gt 0 ]; then
  act "nix profile install ${want_tools[*]}"
  nix profile install "${want_tools[@]}"
fi
if ! { have burl-mcp && have burl-backend; }; then
  act "nix profile install $BURL_FLAKE#burl-mcp #burl-backend #burl-ui"
  nix profile install "$BURL_FLAKE#burl-mcp" "$BURL_FLAKE#burl-backend" "$BURL_FLAKE#burl-ui"
fi

for s in burl-buildslot.sh burl-heavyslot.sh burl-diskwatch.sh zpane.sh claude-usage-watch.sh fleet-launch.sh fleet-end.sh fleet-lib.sh fleet-pane.sh fleet-mcp.sh fleet-brief.sh fleet-refresh.sh fleet-status.sh; do
  [ -e "$bin/$s" ] && continue
  mkdir -p "$bin"
  act "install $s"
  install -m 755 "$skill/scripts/$s" "$bin/$s"
done

if [ "$mod_there" = 0 ]; then
  if [ "$use_nix" = 1 ] && [ -n "${BURL_FLAKE:-}" ]; then
    # publish_mod's own layout (a link to a versioned folder), so a later
    # `nix run <flake>#publish_mod` can replace it: it refuses a plain
    # folder it did not make.
    act "nix run $BURL_FLAKE#publish_mod"
    nix run "$BURL_FLAKE#publish_mod"
  else
    act "copy the mod from $mod_src"
    mkdir -p "$data/burl"
    cp -R "$mod_src" "$data/burl/claude-mod"
  fi
fi

# make_starter <file>: the starter from assets/, or built fresh from this
# skill's text with the installed burl. Its guidance ids go to <file>.guidance-ids.
make_starter() {
  if [ -n "$starter_src" ]; then
    cp "$starter_src" "$1" && cp "$starter_src.guidance-ids" "$1.guidance-ids"
  else
    act "build the starter notebook with make-starter.sh"
    bash "$skill/scripts/make-starter.sh" "$1" >/dev/null
  fi
}

if [ "$with_skill" = 1 ]; then
  act "install the skill in $skill_dest"
  mkdir -p "$data/burl"
  if [ -f "$skill/../VERSION" ]; then ver=$(cat "$skill/../VERSION"); else ver=local; fi
  new=$(mktemp -d "$data/burl/.claude-skill-$ver-XXXXXX") || exit 1
  cp -R "$skill/." "$new/"
  if [ ! -d "$new/assets/claude-mod" ]; then cp -R "$mod_src" "$new/assets/claude-mod"; fi
  if [ ! -f "$new/assets/starter.burl" ]; then
    make_starter "$new/assets/starter.burl" || { rm -rf "$new"; echo "  the starter notebook could not be built; nothing was linked" >&2; exit 1; }
  fi
  # ln -sfn replaces a link without following it, on GNU and BSD alike.
  ln -sfn "$(basename "$new")" "$skill_dest"
  for old in "$data/burl"/.claude-skill-*; do
    if [ -e "$old" ] && [ "$old" != "$new" ]; then rm -rf "$old"; fi
  done
  mkdir -p "$(dirname "$skill_link")"
  ln -sfn "$skill_dest" "$skill_link"
  ok "the skill is in $skill_dest, and Claude Code finds it through $skill_link"
fi

if [ -n "$project" ]; then
  if [ ! -e "$nb" ]; then
    act "put the starter notebook at $nb"
    tmp=$(mktemp -d)
    make_starter "$tmp/starter.burl" || { rm -rf "$tmp"; echo "  the starter notebook could not be made" >&2; exit 1; }
    cp "$tmp/starter.burl" "$nb"
    # Guidance is inert until a person on this machine accepts it, and
    # only a person does: this script accepts nothing. It says where.
    printf '  note     guidance on notes %swaits for you: open %s in burl and press Accept guidance on each\n' "$(tr '\n' ' ' <"$tmp/starter.burl.guidance-ids")" "$nb"
    rm -rf "$tmp"
  fi
  if [ "$mcp_there" = 0 ]; then
    act "claude mcp add -s project $server -- burl-mcp $nb"
    (cd "$project" && claude mcp add -s project "$server" -- burl-mcp "$nb")
  fi
fi

echo
echo "done. Start the coordinator inside zellij with:"
# The single-quoted part is printed for the reader to paste, unexpanded.
# shellcheck disable=SC2016
echo "  BURL_MCP_SERVER=$server BURL_OWNER=<your name> claude -n <project>-coordinator --plugin-dir \"$data/burl/claude-mod\"" '${FLEET_COORDINATOR_SETTINGS:+--settings} ${FLEET_COORDINATOR_SETTINGS:+"$FLEET_COORDINATOR_SETTINGS"}'
echo "(BURL_OWNER is optional: who the fleet waits on; without it the mod says \"you\".)"
echo "(FLEET_COORDINATOR_SETTINGS is optional: a settings file every coordinator starts with, passed as --settings.)"
echo "then read steps/01-coordinator.md."

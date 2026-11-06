# The burl-fleet skill

A Claude Code skill for running several Claude Code sessions on one
project the way burl is built. One coordinator briefs and merges, a
support seat tries to break finished work, and each unit of work gets
its own session, worktree and zellij pane. The rules, plans and TODO
lists live in a burl notebook. `SKILL.md` is where a session starts
reading; this file is for whoever installs or changes the skill.

## Install it

The skill installs from burl's git repository, with nix or without it.

With nix:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#publish_skill'

Without nix, clone the repository and let the bootstrap script install
the skill:

    git clone https://git.sr.ht/~ninjapanzer/burl
    burl/claude-skill/scripts/bootstrap.sh --install-skill

The script first checks for everything the fleet needs. When a piece is
missing, it prints the line that installs that piece on your platform
and installs nothing; [step 0](steps/00-install.md) lists the pieces.
When everything is there, it installs the fleet scripts, copies the mod
from the clone, builds the starter notebook with your installed burl,
and installs the skill. The clone's mod and notebook format should match
the burl you installed, so clone that release's tag:
`git clone --branch v<version> https://git.sr.ht/~ninjapanzer/burl`.

Both ways put the skill in `~/.local/share/burl/claude-skill`, or
`~/Library/Application Support/burl/claude-skill` on macOS, or
`$XDG_DATA_HOME/burl/claude-skill` when that is set. Claude Code finds
it through a link at `~/.claude/skills/burl-fleet`, or under
`$CLAUDE_CONFIG_DIR` when that is set. Running either again replaces the
copy, and either refuses, changing nothing, when one of those paths holds
something it did not make.

From a checkout of burl, `nix run '.#publish_skill'` installs that
checkout's skill. For claude.ai, the last lines `publish_skill` prints
name a `burl-fleet.skill` file to upload, and
`nix build '.#burl-fleet-skill-archive'` builds the same file.

Once it is installed, ask a session to set up a fleet, or read
`steps/00-install.md`.

## What the package adds

This folder holds the skill's text and scripts. Building it adds two
things, so neither can fall behind the rest of the repository:

- `assets/claude-mod`, a copy of `../claude-mod`, the burl mod.
- `assets/starter.burl`, a fresh notebook that `scripts/make-starter.sh`
  makes with this revision's `burl-backend` and `burl-mcp`. It is not
  bit-reproducible: its notes carry the time they were made.

## burl's own fleet

burl's notebook is `burl.burl`, served as `burl-burl`. Every session in
burl's fleet starts with:

    BURL_MCP_SERVER=burl-burl BURL_OWNER=Paul claude -n <session name> --plugin-dir <mod dir>

## Checking a change

`just check mod` runs the skill's six checks with the mod's:

- `claude-skill`: the package and its archive build, `SKILL.md`'s
  frontmatter parses, every script passes `bash -n` and shellcheck, and
  nothing outside the mod names a home folder, an email address or this
  machine.
- `claude-skill-bootstrap`: `scripts/bootstrap.sh --install` in a scratch
  home leaves a notebook whose guidance reads complete, with the mod
  installed both ways; and `scripts/fleet-launch.sh` refuses to start a
  session without `BURL_MCP_SERVER`.
- `claude-skill-publish`: `publish_skill` in a scratch home, including its
  refusals.
- `claude-skill-nonix`: `scripts/bootstrap.sh --install-skill` from a
  clone, on a PATH with no nix and bash 3.2. It also covers the refusals:
  nothing is installed while a piece is missing, each platform gets its
  own install line, and macOS uses its own data folder.
- `claude-skill-bash32`: every script under bash 3.2, macOS's
  `/bin/bash`, at each place that used to break or used a GNU-only form;
  then a sweep for GNU-only forms left in any script.
- `claude-skill-zsh`: every code line in this README and in `steps/`,
  and every install line bootstrap prints, pasted into an interactive
  zsh, with its default options and with `extendedglob`.

All six are in `nix/claude-skill/flake-module.nix`.

# The burl-fleet skill

A Claude Code skill for running several Claude Code sessions on one
project the way burl is built. One coordinator briefs and merges, a
support seat tries to break finished work, and each unit of work gets
its own session, worktree and zellij pane. The rules, plans and TODO
lists live in a burl notebook. `SKILL.md` is where a session starts
reading; this file is for whoever installs or changes the skill.

## Install it

From a checkout of burl:

    nix run .#publish_skill

Or from anywhere:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#publish_skill'

The skill is copied to `~/.local/share/burl/claude-skill`
(`$XDG_DATA_HOME/burl/claude-skill` when that is set). Claude Code finds
it through a link at `~/.claude/skills/burl-fleet`, or under
`$CLAUDE_CONFIG_DIR` when that is set. Running it again replaces the
copy. It refuses, and changes nothing, when either path already holds
something it did not make.

For claude.ai, the last lines it prints name a `burl-fleet.skill` file to
upload. `nix build .#burl-fleet-skill-archive` builds the same file.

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

`just check mod` runs the skill's three checks with the mod's:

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

All three are in `nix/claude-skill/flake-module.nix`.

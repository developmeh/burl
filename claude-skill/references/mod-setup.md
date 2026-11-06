# The burl mod: setup

The mod is a Claude Code plugin that ties a session to its TODO note in
the notebook. It gives a session `bind_todo`, `wait_on` and `wait_off`;
it shows the bound note's done/total in the status line; `/burl-work`
opens a pane listing the lane's TODO lines; and `/burl-fleet` shows every
bound session with its worktree, its build-check slot and what it waits
on.

`assets/claude-mod/` is the mod from burl's own repository, copied in when
the skill is built, so the skill always ships the mod of the same burl
revision. Its README is the mod's full manual.

## What it needs

- Claude Code, started with `--plugin-dir <mod dir>`.
- burl-mcp on `PATH`, unless the mod was installed with burl's
  `publish_mod`, which bakes burl-mcp's store path into the launcher.
- `bash`, `awk`, `head`, `od` and `tr` on `PATH`: the mod's own MCP server
  is a shell script, `bin/burl-notebook`. Linux and macOS have all five.

## Starting a fleet session

Every session in the fleet starts the same way:

```
BURL_MCP_SERVER=<server> BURL_OWNER=<owner's name> claude -n <session name> --plugin-dir <mod dir>
```

- `--plugin-dir <mod dir>` loads the mod from a folder: the skill's
  `assets/claude-mod`, or the copy bootstrap puts in
  `~/.local/share/burl/claude-mod` (`~/Library/Application Support/burl/claude-mod`
  on macOS).
- `BURL_MCP_SERVER=<server>` names the project's MCP server, the one in
  `.mcp.json` (bootstrap registers it as `$BURL_MCP_SERVER`, default
  `burl`). The mod reads the notebook through it, and the session's burl
  tools are named `mcp__<server>__burl_*`. **Set it in the fleet.**
  Without it the mod searches for a notebook by itself (below), and a
  session started in a checkout holding several `.burl` files finds none.
- `BURL_OWNER=<name>` is who the lanes wait on. The status line and band
  say "waiting on <owner> (N)", and the board says "WAITING ON <OWNER>".
  Optional: without it they say "you".

`scripts/fleet-launch.sh` refuses to start a session unless
`BURL_MCP_SERVER` is set, and passes `BURL_OWNER` when the coordinator's
shell has it set.

### The `⚠ plugin:burl:notebook` server is expected

The mod always starts its own MCP server, `plugin:burl:notebook`. With
`BURL_MCP_SERVER` set it runs empty on purpose, so `/mcp` lists it with a
⚠ and no tools. That is the fleet's normal state, not a fault: the tools
come from the server `BURL_MCP_SERVER` names. It never exits, because
Claude Code skips a server that exits at start for 15 minutes.

## Using the mod outside the fleet

With `BURL_MCP_SERVER` unset, the mod serves a notebook itself, from its
own burl-mcp. It takes the first of these that applies:

1. **`BURL_NOTEBOOK`**, a path to a notebook. A relative path is read from
   the folder the session started in. `~` is not expanded.
2. **A search**, which depends on where the session started (symlinks
   followed, as `pwd -P` gives it):
   - inside the home folder: the starting folder, then each folder above
     it, stopping after the first one holding `.git`. The home folder
     itself is never searched;
   - the home folder itself, or anywhere outside it: the starting folder
     only.

   In each folder searched, `project.burl` wins; failing that, the
   folder's only `*.burl`. Several and no `project.burl`: none is
   chosen, and the status line lists them.
3. **Nothing**: the status line says how to create `project.burl`.

A notebook kept directly in the home folder is used only when
`BURL_NOTEBOOK` names it. A file found or named is served only if it
starts with SQLite's header, so an empty file is never touched. A SQLite
file that burl did not make still reaches burl-mcp, which refuses it and
exits (and may switch its journal to WAL): point `BURL_NOTEBOOK` only at
notebooks. After creating a notebook, reconnect `plugin:burl:notebook` in
`/mcp`, or restart the session.

On macOS the mod cannot read which notebook its server chose (it reads
Linux's `/proc`), so the status line names none. The notebook is served
all the same.

## Settings

All are environment variables, read when Claude Code starts.

| Variable | What it does |
| --- | --- |
| `BURL_MCP_SERVER` | The project's MCP server; the mod's own then runs empty. Set it in the fleet. |
| `BURL_OWNER` | Who waits are on. Default "you". |
| `BURL_NOTEBOOK` | The notebook to serve, ahead of the search. Unused when `BURL_MCP_SERVER` is set. |
| `BURL_MOD_SLOTS_DIR` | The build-slot folder the board reads. Default `~/.claude/burl-slots`. |

`burl-buildslot.sh` writes its lock lines to `BURL_SLOT_DIR` (same
default). If you move one, set the other to the same folder, or the board
shows no slots. With no slot folder at all, the board leaves its slots
line out.

## What it reads from the machine

- **The notebook**, through `BURL_MCP_SERVER`'s server or its own.
- **The build slots**, from the slot folder above.
- **The other sessions**, from their messaging sockets
  (`$XDG_RUNTIME_DIR/cc-socks/<pid>.sock`) and their `/proc` entries.

## Checking it

- `claude plugin validate <mod dir>` checks the manifest and hooks.
- `claude plugin test <mod dir>` runs its own tests, when the installed
  Claude Code has `plugin test`.
- `/mcp` in a fleet session: the `BURL_MCP_SERVER` server connected with
  tools, and `plugin:burl:notebook` with ⚠ and none.
- In a session: `bind_todo {note: <TODO note id>, worktree: "<path>"}`.
  The status line shows `<done>/<total>`; "no worktree" in the answer
  means the TODO note lacks its `worktree:<path>` pair.

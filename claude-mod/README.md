# The burl mod for Claude Code

A mod for Claude Code that ties a session to a todo list kept in burl. It
is for anyone who keeps their work in burl and runs Claude Code beside it,
and covers installing the mod, how it finds your notebook, and what each
part shows.

burl is a notes app. A notebook is one `.burl` file holding a tree of
notes, and a note can be a todo.txt list: one task per line, a done task
starting with `x`. burl-mcp is burl's MCP server, which gives Claude tools
to read and write a notebook; the mod starts one for each session.

Once a session is bound to a todo note, the status line under the prompt
reads like this (Claude Code puts `⚠ burl:` in front of every line a mod
writes there):

    ⚠ burl: release-1.2 2/4 2m | project.burl

`release-1.2` is the note's name, `2/4` how many of its lines are done,
`2m` how long ago they were read, and `project.burl` the notebook they came
from. A pane beside the chat lists the lines themselves, and a fleet board
lists every Claude Code session on the machine with the note each one is
working.

To run several sessions on one project with the mod, the way burl itself
is built, install the burl-fleet skill too: `nix run .#publish_skill`
(see `../claude-skill/README.md`). The skill ships this mod with it.

## Installing it

Install burl first, as its README's Install section says. On Linux,
`install.sh` puts `burl`, `burl-backend` and `burl-mcp` on your `PATH`.
With Nix, the default package is the app alone, so add the command-line
tool that creates notebooks:

    nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-backend'

Then install the mod into your home folder with one command, which needs
Nix with flakes enabled:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#publish_mod'

The mod lands in `~/.local/share/burl/claude-mod` on Linux (under
`$XDG_DATA_HOME` when that is set) and in
`~/Library/Application Support/burl/claude-mod` on macOS. The installed
copy runs burl's MCP server, burl-mcp, from the Nix store, so nothing else
needs installing. The command's last line prints the command that starts
Claude Code with the mod:

    claude --plugin-dir ~/.local/share/burl/claude-mod

The mod's launcher is a shell script that needs `bash`, `awk`, `head`, `od`
and `tr` on your `PATH`, which Linux and macOS systems have.

Start Claude Code that way each time you want the mod. Running the install
command again replaces the installed copy. It never changes `~/.claude` or
any Claude Code setting.

The mod publishes each seat's file under `~/.claude/burl-mod/seats` and reads
Claude Code's own `sessions` folder beside it. A session started with
`CLAUDE_CONFIG_DIR` set uses that folder in place of `~/.claude`, for both. The
build slots stay under `~/.claude/burl-slots`, where `burl-buildslot.sh`
writes them.

The folder above `claude-mod` is also a plugin marketplace, so Claude
Code's plugin manager can install the mod from there instead, and every
session then starts with it. The command
prints the two lines; on Linux they are:

    claude plugin marketplace add ~/.local/share/burl
    claude plugin install burl@burl

Claude Code can also install the mod straight from the repository, over
SSH:

    /plugin marketplace add git@git.sr.ht:~ninjapanzer/burl
    /plugin install burl@burl

A copy installed that way finds burl-mcp on your `PATH`: with Nix, install
it as `burl-backend` is installed above, ending in `#burl-mcp`.

The `https://git.sr.ht/...` address does not work there: Claude
Code clones an HTTPS address only when it ends in `.git`, and sr.ht does
not serve the repository at that address.

## Your first session

Start Claude Code in a project that has a notebook called `project.burl`
at its top. If there is none yet, create one:

    burl-backend create project.burl

Make a todo.txt note in it, in burl or by asking Claude:

    Make a todo.txt note called "TODO release-1.2" with three tasks.

Claude answers with the new note's id; asking Claude to list your notes
shows every id. Then ask Claude to bind the session to the note:

    Call bind_todo with note 12.

The status line shows the note's count from then on, and the work pane, a
panel listing the note's lines, opens beside the chat. Until a notebook is
found, `bind_todo` cannot reach one and says so: "The burl MCP server is not
connected in this session: reconnect it with /mcp, then retry." `wait_on` and
`wait_off` say the same.

## How the mod finds your notebook

The mod starts its own copy of burl-mcp for each session, on the notebook
it finds. It looks in this order and stops at the first match:

1. `BURL_MCP_SERVER`, when it is set. The mod starts nothing and reads
   through the MCP server of that name, one you registered yourself.
2. `BURL_NOTEBOOK`, a path to a notebook. A relative path is read from the
   folder the session started in.
3. A search, which depends on where the session started:
   - Somewhere inside your home folder: the starting folder, then each
     folder above it, stopping at the top of the git repository it is in.
     Your home folder itself is never searched.
   - Your home folder itself, or anywhere outside it: the starting folder
     only.

   In each folder searched, `project.burl` wins; failing that, the
   folder's only `.burl` file. When a folder has several `.burl` files and
   no `project.burl`, the mod picks none of them and says which it found.
4. Nothing. The status line says so and gives the command that creates
   `project.burl`.

A notebook kept directly in your home folder is used only when
`BURL_NOTEBOOK` names it, so a session started in, say, `~/Downloads`
never opens it by accident.

The starting folder is the real one with symlinks followed (`pwd -P`): a
session started in a symlinked folder searches the folders the link points
into. A file found by the search, or named by `BURL_NOTEBOOK`, is served
only if it starts like a database. Anything else, an empty file included,
is left untouched and the status line says so.

To point one session at a different notebook, set `BURL_NOTEBOOK` when you
start it:

    BURL_NOTEBOOK=~/notes/team.burl claude --plugin-dir ~/.local/share/burl/claude-mod

To use a burl-mcp you registered yourself, name it in `BURL_MCP_SERVER`:

    claude mcp add notes -- burl-mcp ~/notes/team.burl
    BURL_MCP_SERVER=notes claude --plugin-dir ~/.local/share/burl/claude-mod

After you create a notebook in a session that found none, reconnect the
mod's server in `/mcp` (it is listed as `plugin:burl:notebook`), or
restart the session. A reconnect looks for the notebook again.

## Settings

Each setting is an environment variable read when Claude Code starts.

| Variable | What it does |
| --- | --- |
| `BURL_NOTEBOOK` | The notebook to use, ahead of the search above. |
| `BURL_MCP_SERVER` | An MCP server you registered, used instead of the mod's own. |
| `BURL_OWNER` | Who waits are on: `waiting on <owner> (N)`. Without it, `you`. |
| `BURL_MOD_SLOTS_DIR` | The folder of build-slot lock files the fleet board reads. |

## What the mod adds

**`bind_todo`** is a tool the model calls with a todo.txt note's id. It
binds the session to that note: the status line shows the note's name, its
done and total count, and the age of the count. `bind_todo` with `off`
unbinds. A note titled `TODO release-1.2 (2026-11-06)` is shown as
`release-1.2`.

**The band** above the prompt shows the same count, the note's parent, and
the first line still open. It is hidden while the work pane is open.

**`/burl-work`** opens the work pane beside the chat: the notebook, the
note's parent, and every line of the note, done ones ticked; a note too
long for Claude Code to hand the mod whole shows its first lines, under
the count of the whole note. When a
session binds a note, the mod opens the pane by itself. A pane the mod
opens is drawn at 110 columns or wider once someone has typed
`/burl-work`. Closing the pane by hand takes that back until `/burl-work`
is typed again; until then it is drawn only at 144 columns or wider.

**`wait_on`** is a tool the model calls when it has stopped for an answer.
It names a burl question by its link, in the form `burl_question_ask`
hands back:

    wait_on {"question": "burl://note/1135#01a1aaf232787e6b8d517a3169f2932a"}

A link to a whole note, `burl://note/1135`, waits on every question in it
that is unanswered at that moment. The note can also be named by its
stable id, as in the `link` that `burl_question_ask` and `burl_note_read`
give: `burl://note/01a24b663fca747483efeb590c9c0c1c`, with or without
`#` and the question's id. A wait on something that is not a burl
question takes a few words instead:

    wait_on {"reason": "the release sign-off"}

The status line and the band then end with `waiting on you (N)`, and
`/burl-work` lists each wait under the todo lines, with each question as a
link that opens burl at it. A question drops by itself once it is answered,
closed as stale, or its note is deleted, at the end of the session's next
turn.

**`wait_off`** removes a wait by the id `wait_on` answered with
(`wait_off {"wait": "w3"}`), by a question's link, or `"all"`, which also
answers plainly when nothing is waiting. Waits last
as long as the session: a `/clear` or a restart drops them, as it drops
the binding.

**`/burl-fleet`** opens a board of every Claude Code session on the
machine: its name, model and state, the note it is bound to with its
count and next line, and what it is waiting on. Every session's waits are
listed at the foot, under `WAITING ON YOU`. When a folder of build-slot
lock files exists (`~/.claude/burl-slots`, or `BURL_MOD_SLOTS_DIR`), the
board's header also names who holds each slot.

## When something looks wrong

**`/mcp` shows `⚠ plugin:burl:notebook` with no tools.** The mod's own
server found no notebook, or `BURL_MCP_SERVER` is set and it runs empty on
purpose, leaving the server you named to do the work.

**The status line says `no notebook found`.** The search above found
nothing. Create `project.burl` where the session started, or set
`BURL_NOTEBOOK`, then reconnect `plugin:burl:notebook` in `/mcp`.

**The status line says `several notebooks in ...`.** A folder holds more
than one `.burl` file and none is called `project.burl`. Set
`BURL_NOTEBOOK` to the one you want, or rename it `project.burl`.

**The status line says `... is not a burl notebook`.** The file the search
found, or the one `BURL_NOTEBOOK` names, is not a notebook: an empty file,
or some other kind of file with a `.burl` name. The file is left as it
is. Create a real one with `burl-backend create`, or point
`BURL_NOTEBOOK` at one.

**`/mcp` shows `plugin:burl:notebook` failed after pointing it at another
app's database.** burl-mcp opens any SQLite database it is given, refuses
one that burl did not make, and exits, and on the way it can change the
file (switching its journal to WAL). Claude Code then skips the server
for 15 minutes. Point `BURL_NOTEBOOK` only at burl notebooks, and reconnect
the server in `/mcp` once it does.

**The status line names no notebook on macOS.** The mod reads which
notebook its server chose from Linux's `/proc`, so on macOS the status
line and the work pane leave the name out, and say nothing when no
notebook was found. The notebook is still found and served the same way;
`/mcp` shows whether `plugin:burl:notebook` has tools.

## References

**publish_mod.** The flake app `publish_mod` in `nix/claude-mod/flake-module.nix`.

**The launcher.** `bin/burl-notebook`: the search, and the empty server it
runs when it serves no notebook.

**The repository.** `https://git.sr.ht/~ninjapanzer/burl`; mailing list
`~ninjapanzer/burl-devel@lists.sr.ht`.

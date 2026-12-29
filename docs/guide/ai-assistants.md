# AI assistants

[Guide](README.md)

How to let an AI assistant read and write a notebook through `burl-mcp`, what it can and cannot do there, and how you keep control. For people who already have a notebook and an assistant that supports MCP (the Model Context Protocol, the standard way assistants such as Claude Code call outside tools).

## Connect an assistant to a notebook

You point the assistant's MCP configuration at `burl-mcp` followed by the path of one `.burl` file. With Claude Code, one command registers it for your user:

    claude mcp add burl -s user -- burl-mcp /path/to/notes.burl

Any other MCP client takes the same two pieces, a command and an argument. In a client that reads a `.mcp.json` file the entry looks like this:

    {
      "mcpServers": {
        "burl": {
          "command": "burl-mcp",
          "args": ["/path/to/notes.burl"]
        }
      }
    }

`burl-mcp` ships as its own package. The Linux installer includes it. The macOS release zip includes it too, and `/Applications/burl.app/Contents/MacOS/install-cli` links it onto your `PATH`. With Nix it is `nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-mcp'`; see the README's [Install](../../README.md#install) section. The client starts `burl-mcp` itself, so nothing listens on a port and there is nothing to start or stop by hand.

The notebook is fixed by that configuration. An assistant cannot ask the server to open a different file. If the path does not exist, `burl-mcp` refuses to start and suggests `burl-backend create PATH` or creating the notebook in burl first. To work in two notebooks, register two servers under two names.

`burl-mcp --version` prints the installed version. After you upgrade burl, a running `burl-mcp` switches to the new build before it answers the assistant's next request, and the session carries on. An older `burl-mcp` cannot switch, so after the first upgrade onto a build that can, restart the assistant's MCP server once.

Add `--as NAME` after the path to name the assistant. Its writes and remarks then carry that name; without it they read "burl-mcp on <host>".

With `--count-recipes` beside `--recipes`, `burl-mcp` counts which kinds of steps sent recipes use, never your text, in a file on this computer. See them with `burl-backend recipe-counts PATH`, delete them with `--delete`, and leave out the flag to stop. It is off unless you turn it on.

## Which files an assistant can reach

The assistant can attach any file that your user account can read, from any folder. The file then travels with the notebook when you sync or send it, so look at the path before you allow the call. The answer names the file that was attached, with links followed. A device or a pipe cannot be attached.

The assistant can also create another notebook, or preview a merge from a copy, in any folder your user account can reach. A new notebook's name ends in `.burl`, and it is never written over a file that is already there; look at the path before you allow the call. A preview changes neither notebook.

Restart the assistant's MCP server after you change its arguments.

## Use the notebook while burl has it open

You can keep burl open on the same file while the assistant works. Burl shows the assistant's writes within a frame, and the footer's `saved` time moves as it saves.

The assistant edits by line, not by replacing whole notes, so your typing and its edits merge. When it changes a line you are editing at that moment, your version stays and a mark appears in the gutter beside the line. The blue `N conflicts` chip beside the footer's bell counts it. Click the mark to unfold both versions in full, and keep yours or take theirs. [Resolve a write conflict](../how-to/resolve-a-write-conflict.md) walks through it.

The assistant's server also keeps the notebook small. Once it has saved and then gone two minutes without a request, it compacts the notebook if enough old versions have piled up: it clears out the earlier states burl no longer keeps and shrinks the file. It waits while burl has the notebook open for editing, or while another program is writing to it. A request that arrives during a compaction is answered when it ends, and a second assistant that writes meanwhile is told to try again in a few seconds.

## What an assistant can do

The assistant gets a tool for each of these:

- **Read.** List the tree, read a note or one heading of it, search the text, follow backlinks and outgoing links, list attachments, and read tasks.
- **Write.** Create, rename, move, change the format of, and delete notes; restore deleted ones; add or change lines; add and remove attachments; create, edit, complete, move and delete tasks; keep a search as a saved view.
- **Archive.** Archive a note and every note under it. An archived note refuses every other write, including new children, notes moved or restored into it, and guidance, so an assistant cannot change what you have put away.
- **Ask.** Put a question in a note and read your answer later (see below). Close a question nobody will answer, so it stops counting as open, or reopen one; see [closing a question](remarks-and-questions.md#close-a-question-nobody-will-answer).
- **Read and write remarks.** List the remarks you wrote in your notes; the assistant treats them as feedback addressed to it. It can also add a remark of its own, remove one, and restore one it removed. Its remarks show its name; see [remarks](remarks-and-questions.md).
- **Create a new notebook.** Make a separate `.burl` file at a path it names. The server keeps serving the original notebook.

Your client lists the exact tools and their descriptions when it connects; the list changes between releases, so it is not repeated here.

## Reintegrating a copy with an assistant

An assistant that can run shell commands can drain a copy back into your notebook and settle what conflicts, which is useful when you are debugging a merge together. It does that with `burl-backend`, not with the MCP tools:

    burl-backend report notes.burl copy.burl     # what the drain would do, writing nothing
    burl-backend merge notes.burl copy.burl      # apply it; exits 2 if conflicts were queued
    burl-backend conflicts notes.burl            # base, mine and theirs for each queued conflict
    burl-backend resolve notes.burl ID theirs    # or mine

Through the MCP tools alone, an assistant only reports: it can say what a drain would do and list the conflicts a past drain left, and it cannot apply a drain or answer a conflict. So an assistant without a shell leaves the drain to you, in burl or with the same commands. The full set of commands is in `burl-backend`(1), and [Reintegrate a copy](../how-to/reintegrate-a-copy.md) walks through the steps.

## What an assistant cannot do

- **Answer a write conflict.** When two writers change the same line at once, the assistant can list the line and show base, mine and theirs, but only you decide, in the gutter.
- **Accept guidance.** The MCP tools have no way to accept rules written for the assistant; you accept them in burl or with `burl-backend guidance` (next section). An assistant with a shell can run that command too, so accept only guidance you have read.
- **Answer your questions.** It asks and reads your answers, and no tool answers one. Its line-editing tools can still tick a checkbox like any other text, so a question counts as answered by you only if you ticked it.

## Write guidance for an assistant

Guidance is a set of rules attached to a note, for any assistant that works in that note or below it. The rules apply to every descendant, travel inside the `.burl` file, and have no effect until someone accepts them on this machine.

To write guidance, open the note and find GUIDANCE in the [context column](notebooks-and-tree.md#the-parts-of-the-window). Press `[ show ]` to open an empty box and type the rules. `[ hide ]` closes the box. Guidance is shown on demand; nothing is remembered when you leave the note.

The assistant reads the guidance that governs a note before it works there. Guidance on a note's ancestors applies too. If any of it is not yet accepted, the assistant gets none of the guidance and is told which note is blocked, because a partial set of rules would be a different set.

An assistant can also write guidance, but doing so never accepts it. Every change to the text invalidates your earlier acceptance, so rules an assistant wrote for itself stay inert until you read and accept them.

## Accept guidance

When a note you are viewing has guidance this machine has not accepted, a strip appears at the bottom of the window: `this machine has not accepted "<title>"'s guidance`. Press `Show to accept` to display the rules, read them, then press `Accept guidance`. `Not now` dismisses the strip for that note. The bell's **To accept** tab lists every note whose guidance waits for you on this computer; see [the bell in the footer](remarks-and-questions.md#the-bell-in-the-footer).

While guidance waits for your press, the box shows it as written, every line: markdown marks such as `##`, a link with its address, and an HTML comment are all there to read. Its heading says `GUIDANCE - waiting, shown as written`. A line that holds a character burl cannot draw, such as a zero-width space or a letter outside its font, shows `?` for that character and ends with `(this line has characters burl cannot draw)`. When the text is longer than the box, the last row of the box says how many lines are below, and how many of those are marked. After you press `Accept guidance` the box shows the text formatted.

The press accepts the text the box shows. If the guidance was changed after the box drew it, nothing is accepted: the footer says `The guidance changed. Read it again.` and the box shows the new text.

Guidance on an ancestor is accepted where it lives. GUIDANCE in the context column lists the ancestors that carry their own guidance, marked accepted or not; clicking one takes you to it.

Acceptance is also available from the command line, which is how you handle a note without opening burl:

    burl-backend guidance notes.burl NOTE show
    burl-backend guidance notes.burl NOTE accept

`NOTE` is a note's id or stable id. See [stable ids](notebooks-and-tree.md#stable-ids-and-history). `show` prints every level of the chain, outermost first. `accept` prints the text and who last changed it, then waits for you to type `accept` at the terminal; it needs identity on for the notebook (Settings > Identity) and your key unlocked, and it does nothing when run from a script. The other verbs are `unaccept`, `stop`, `unstop`, `enable` and `disable`; each asks for its own name the same way and needs identity on too. Only the command line withdraws an acceptance or sets a stop, so a notebook with identity off turns identity on first. `stop` makes a note the end of the chain, so its descendants inherit nothing from above it.

Guidance you signed before burl began counting signed guidance keeps its old signature until the note is saved again. To sign all of it in one run, on a machine that holds your key:

    burl-backend guidance notes.burl sign-again --list
    burl-backend guidance notes.burl sign-again

`--list` shows each note that holds guidance and what the run would do. The run signs only notes whose guidance this machine's key already signed, after you type `yes` at the terminal. Notes another machine or person signed are listed and left: the run is made again on the machine that signed them.

### Turn guidance off for a file

A notebook you received from someone else can carry guidance that wants to instruct your assistant. In Settings (F10 > Settings, or Ctrl/Cmd+,) a row near the middle reads `Guidance in force` or `Guidance not in force`, with a `Turn off` or `Turn on` button. With guidance off, the file's guidance is present but the assistant is not given it. The row reads `No guidance in this file` when there is none to decide about. From the command line, the same switch is `burl-backend guidance notes.burl NOTE disable` and `enable`.

## Ask and answer questions

An assistant can put a question in a note. It appears as a heading with a list of choices under it, and you answer by clicking a choice or typing in the short field. Pick-one questions allow one answer; pick-any questions allow several; an `Other` field takes free text. The answer is stored as plain markdown in the note. [Remarks and questions](remarks-and-questions.md) covers the controls.

The assistant can read the answers back at any time. When it is Claude Code, `burl-mcp` also messages the session that asked once you answer, so an idle session wakes up. It also sends one message when the question is closed as stale. That happens when you or another assistant closes it, or when its note is archived. This works only while that session and its `burl-mcp` process are still running, and `burl-mcp` prints the session it will message on its error stream when it starts.

## Questions this page answers

- How do I connect an assistant to a notebook?
- What does the MCP configuration entry look like?
- Can the assistant work while burl has the file open?
- What happens when the assistant and I edit the same line?
- Can an assistant reintegrate a copy or resolve its conflicts? Can it answer a write conflict or accept guidance?
- What is guidance, and how do I accept or turn it off?
- How does an assistant ask me a question?

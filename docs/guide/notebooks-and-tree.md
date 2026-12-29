# Notebooks and the note tree

[Guide](README.md)

This page covers creating, opening and saving a burl notebook, and arranging the notes inside it. It is for anyone using the desktop app (`burl-ui`).

A notebook is one `.burl` file. Inside it, notes form a tree, and every note is both a folder (it can hold child notes) and a document (it has a body).

## The parts of the window

- The **tree pane** is the left column: one row per note, nested by parent.
- The **body** is the selected note's text, in the main pane. It shows as the **reading view** (formatted text you can click) until you start editing; the **editor** is the same text as typed source.
- The **gutter** is the narrow strip left of the body text, where marks for remarks and changed lines appear.
- The **context column** is the right-hand column. Its sections have capitalized names, such as BACKLINKS, ATTACHMENTS, TODO, ANNOTATIONS, GUIDANCE and SEARCHES, and show only what applies to the open note.
- The **footer** is the strip along the bottom. It holds the menu button, the time of the last save, and **chips**: small labels such as `read-only`, `nav` or `src`, and `changes`.

## Open, create and save

Press F10 (or click the footer's menu button) and pick **New database...** or **Open database...** (the menu says "database" where this guide says notebook). **Save** and **Save as...** are under **Save and export >**. The keys are Ctrl/Cmd+N, Ctrl/Cmd+O and Ctrl/Cmd+S; see [keyboard shortcuts](keyboard.md). **Get notebook...**, in the same menu, [gets a notebook from another computer](export-and-sync.md#get-a-notebook-from-another-computer).

- `burl-ui notes.burl` opens that file, and creates it with a small demo tree if it does not exist.
- `burl-ui` with no file starts an in-memory notebook. **Save as...** gives it a file and you keep editing there. While it holds no note, the page lists up to eight recent notebooks under its hints, the newest first; press a name to open it, or rest the pointer on it for its path. The page also has a button, **Get a notebook from another computer**.
- **Open recent >** lists the last eight notebooks.
- Edits autosave on an interval, and quitting saves. Both are settings; see [configure burl](../how-to/configure-burl.md).

## Make, rename and move notes

Select a row in the tree on the left, then:

| Do this | Key |
|---|---|
| New sibling note | Enter |
| New child note | Shift+Enter |
| Rename | F2 |
| Delete | Delete or Backspace |
| Nest under the note above / move out | Tab / Shift+Tab |
| Reorder among siblings | Alt+Up / Alt+Down |

The same actions (New sibling, New child, Rename, Delete) are in the right-click menu on a row. To move a note anywhere else, press and hold on its row for about a third of a second, then drag it. Dropping outside the tree moves nothing.

Arrow keys walk the tree; Alt+Left goes back through the notes you reached by following links.

## Show note ids

Every note has a number, its note id. An assistant working through burl-mcp names a note by it, and Find (Ctrl/Cmd+G) opens a note when you type its number. To see each note's number at the right end of its row, tick **Show note ids** in Settings (Ctrl/Cmd+,), or press Ctrl/Cmd+J. A title too long for the row is cut short before the number. burl remembers the choice the next time it starts.

Settings also has **Show frame view**, a small readout at the top right of the note of how hard burl is working to draw the window. It shows frames a second, how long a typical frame and a slow one take, pauses over 250 ms, and a strip of the last 120 frames. It starts off at every launch.

## Undo

Ctrl/Cmd+Z undoes the last delete, create, rename, move or archive. Ctrl/Cmd+Shift+Z or Ctrl/Cmd+Y redoes it. The footer says "nothing to undo" when there is nothing to undo.

## Archive a note

Right-click a row and choose **Archive**. burl asks first, because the note moves under a single **Archive** section at the top of the tree and becomes read-only, along with every note under it. Drag a note out of the Archive to restore it and everything under it. You cannot drag a note into the Archive or under an archived note; archive it instead. Searches skip archived notes unless you turn on the `archived` toggle (see [search](search.md)).

## Stable ids and history

Right-click a note, choose **Copy reference** > **as link**, and paste: you get `burl://note/<id>`, where `<id>` is a 32-character stable id. Rename that note and move it under another parent, and the link still opens it, because the id never changes. Every line of a note has an id too, and a copy of the notebook keeps all of them, which is how an imported copy lines up with yours. Ids also appear in `[[Title::<id>]]` links and `![[Title::<line id>|label]]` embeds (see [links](links.md#link-to-a-note)), in `burl-backend export` output, and as the NOTE argument of `burl-backend guidance`.

Every save that changes the notebook records a checkpoint, an earlier state of the whole notebook, and burl thins checkpoints as they age: it keeps every one from the last hour, then one per 10 minutes, and fewer still after two days. This matters when you import an old copy: a copy that split off before your oldest kept checkpoint is refused (see [bring changes back](export-and-sync.md#bring-changes-back)). burl also takes a snapshot just before a note is deleted or a copy is imported. burl keeps these earlier states for its own merges; the app has no command that goes back to one. Archiving a note drops none of its older versions by itself: a later compaction of the file drops the ones that nothing else still holds.

[The merkle merge, as a working model](https://developmeh.com/merkle-merge-explainer.html) shows how a merge works. [How burl stores a notebook](https://developmeh.com/how-burl-stores-a-notebook.html) gives burl's exact bytes, the numbers and the thinning schedule.

## Note format and icon

Right-click a row and choose **Format:** to pick plain, markdown, todotxt (the menu's name for todo.txt), richtext, code or recipe. See [writing](writing.md) for what each does.

Choose **Icon...** (or Ctrl/Cmd+I) to give the note a marker symbol: `.`, `*`, `+`, `-`, `!`, `?`, `#` or `@`.

## Read-only notebooks

A `read-only` chip in the footer means the selected note is archived, the file was written by a newer burl, or another program holds the notebook. In the last case the footer counts "waiting N s" and the notebook becomes writable in place when the other program lets go. If another program (such as an assistant, see [AI assistants](ai-assistants.md)) changes the notebook while it is open, the footer says "changed by another program - reloaded".

A notebook written by a newer burl than the one you run opens, and you can read it. Saving is not allowed: burl-ui shows the `read-only` chip, and burl-backend refuses each command that writes, naming the schema it does not recognize. burl-mcp still reads, and it keeps a change it can in the notebook's write log and says so. The newer burl adds that change the next time it opens the notebook. A burl router that is older than the notebook will not serve it, and an older burl cannot merge a copy file made by a newer one, or the other way round. Nothing in the file is lost. The first newer burl to open an older notebook converts it for good, and no older burl can write it again. Upgrading every burl that opens the notebook together is the simple way. Burl 1.80.0 is where the notebook format moved to v38.

Burl 1.86 moves the notebook format to v46, and updating every computer and phone together is the simple way. A router does not move a notebook to the new format by itself, and does not serve it until you do: run `burl-backend router upgrade NAME` on the computer that runs the router. After that, computers and phones on 1.85 go on syncing the notebooks they already have with a home on 1.86, both ways. Update a phone before you add a notebook to it: a phone on 1.85 that adds one from a home on 1.86 cannot sync it until the app is updated. Merging a copy file made by 1.86 does not work on 1.85. A notebook file that 1.86 has upgraded is read-only on 1.85, whether it is the same file or a whole copy fetched from an updated home. With 1.86 you accept every guidance note and every recipe again, once on each computer, because an accept made before 1.86 carries no signature and no longer counts. Until you do, an assistant gets none of a note's guidance, and a recipe with a schedule or a trigger does not start by itself; `burl-backend recipes due PATH` names each such recipe, and the bell's **To accept** tab lists everything that still waits.

## Open a notebook from a link

`burl-ui` accepts a `burl://` link as its argument. `burl://open/PATH` opens that file, or raises the window that already has it. `burl://note/ID` goes to that note, in the running burl that holds it or in a recent notebook that does. A link to a note in none of them opens an empty window; if the link also names its notebook, that window asks the computers on your network once, by eight characters of the notebook's id, which one serves it. The question names no person and no file, and nothing is fetched until you press **Get notebook...**. burl then asks where to save the notebook, with its name filled in, in the folder of the notebook you last had open; after **Get notebook** you give the other computer's code or pair as for **Pull**, and the notebook opens at the linked note. A file that is already there is never written over. Clicking such a link works on macOS, and on Linux once burl is registered: the curl installer does that, and with Nix you run `burl-register-desktop` once (see the [README](../../README.md#install)). See [settings and command line](settings-and-command-line.md) for the command line.

## Questions this page answers

- How do I start a new notebook, or open one?
- How do I make a note inside another note?
- How do I move or reorder notes?
- Can I undo a delete?
- What does Archive do, and how do I get a note back?
- How do I see a note's id number in the tree?
- What is a stable id, and how do I copy a link to a note?
- How long does burl keep earlier states of my notebook?
- Why does the footer say `read-only`?
- What is the `.burl` file?

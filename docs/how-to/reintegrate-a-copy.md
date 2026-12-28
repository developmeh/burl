# How to reintegrate a copy

Take a `.burl` you published, worked on somewhere else, and want back —
and drain its changes into the database you are sitting in front of.

This is ticket #149. The engine is [ADR-0026](../adr/0026-merkle-roots-are-named-roots-with-lifecycles.md)
and `backend/src/burl/import.cr`; what follows is the part you touch.

## Before you start: what makes a file importable

Not any `.burl`. What a drain needs is **a tree both files agree they
once held** — the base a three-way merge reads both sides' changes
against. There are two ways to have one, and burl tries them in that
order.

The strong one is a copy burl itself wrote: *Save and export > Save as...* in the menu (F10, or the footer's menu button), or
`Database#save_copy_to` and `#publish_copy_to` underneath it. All three
stamp the same two things: a shared id in both files, and a **fork
point** naming the tree they diverged from.

That stamp is a stamp rather than a guess because a three-way merge with
a guessed base is worse than no merge at all: it reads every change
either side made since the guess as a change to be applied, in both
directions.

The fork point is not bookkeeping. It is a *named* root, and a named
root is the only kind `#compact!` will not collect — so the tree your
copy forked from is still there when you come back next month. Nothing
else retains it: on the two real databases measured for #195,
`merkle_roots` held exactly one row, the live one.

The weaker one is **discovery**, and it is what makes a copy taken
outside burl — `cp`, a file manager, a sync folder — importable too
(#195). Nothing stamped such a file, so there is no fork point to look
up; burl intersects the root hashes the two stores *name* and takes the
newest tree both of them still name. No id, no pin, no cooperation from
whoever made the copy. How the bytes were copied is not something a file
records, and it was never what made a base knowable.

What discovery needs is that something on each side still names the tree
they parted at. A copy-out names one for good, which is the pin above —
so any database that has ever produced a copy carries a shared tree its
`cp`s inherit. A delete on either side names the tree it was about to
orphan. A divergence that is only edits and new notes names nothing new;
if neither file happens to still name an older shared tree, the drain
refuses with *no common root*. Both stores usually still hold the
objects — but neither one calls them anything, and an unnamed tree is a
tree the next `compact!` is free to collect, so it is not something a
merge can be promised on.

Until v1.14 *Save a copy...* wrote a file this page told you to import
and burl always refused, because only `#publish_copy_to` stamped and
nothing outside the specs called it. Such a file drains now — it is
stamped like its sibling, and would be discoverable even if it were not.

| refusal | what it means |
|---|---|
| no common root | neither file still names a tree the other names, so there is no state both sides agreed on to merge from |
| the only tree in common is the empty one | every database passes through the empty tree; sharing only that is a coincidence, not a history |
| this copy lacks lines that fork started from | the fork was made in another copy of this notebook, and this copy has not synced with it since: import the fork where it was made, or sync with that copy first |
| already consumed at this state | you drained this copy and nothing has changed on it since |
| the source is a newer schema | the copy came from a later burl than this binary |

A refusal leaves the picker open with the reason on its hint line, so
the next move is picking a different file out of the list you are
already looking at.

## Follow along: the pair every screenshot below is taken from

The two databases in these images are not staged. They are this
repository's playground fixtures, and building them takes a couple of
seconds:

    nix develop .#backend -c crystal run seed_playground.cr
    nix develop .#backend -c crystal run play.cr -- fork

Under nix because `backend/` cannot be built out of a bare checkout —
the `cmark` shard's postinstall wants `cmake`, which the repo's
`CLAUDE.md` explains at length. Inside a shell that already has the
shards, the `crystal run` halves are the whole command.

`seed_playground.cr` writes a small world — `Home`, `Projects`, a
`Journal`, a `todo.txt` — checkpoints it by name, and then wrecks it, so
that #153's revert has something to undo.

`play.cr -- fork` is the half that matters here. It publishes
`playground-travel.burl` through the same `publish_copy_to` the menu's
*Save as...* calls, so the fork pin is a real one and not a fixture
pretending — and then edits **both** files, arranging one case of every
tier a drain has to handle:

| what the fork does | which side | how the drain answers it |
|---|---|---|
| appends to **Burl history**'s body | home | applied, silently |
| moves **Burl history** under **Home** | travel | applied, silently — a body edit and a move are different fields of the same note |
| creates **Written at home** / **Written on the road** | one each | both survive; nothing has to be chosen |
| deletes **2026-08-22** / appends to it | home / travel | the note comes back. A deletion never eats a change made somewhere else |
| rewrites **Old idea**'s one block | both | queued — the conflict §4 answers |

That last row is why there is exactly one conflict in the resolver
below, and the four above it are why the other seven notes never ask you
anything.

Neither `.burl` is tracked. They are output, they regenerate in seconds
from two scripts that *are* tracked, and `.gitignore` names them so that
following this page leaves you nothing to commit.

To rebuild the images rather than the databases:

    nix build .#burl-ui --out-link result-ui
    nix shell nixpkgs#xvfb-run -c ./docs/how-to/regenerate-screenshots.sh

It needs the pair above to exist and refuses with the command to make it
if not. Every image on this page comes out byte-identical, which is the
only reason a screenshotted how-to can be trusted a release later.

## 1. Where you are starting

Home, before anything is drained. Two notes here matter: **Old idea**,
which both sides have edited, and **Written at home**, which only this
side has.

![The tree before importing](img/merge-01-home.png)

And the copy, at the same moment, because a drain needs somewhere to
come from. Same tree, three differences worth finding: the footer names
the other file, **Written on the road** stands where home has **Written
at home**, and `Journal` still has a child — `2026-08-22`, which home
deleted and this side kept writing in.

![The travel copy, before it is drained](img/merge-01-travel.png)

## 2. Open the menu

`F10`, or the `menu` button at the far left of the footer.

![The menu, with Import from a copy](img/merge-02-file-menu.png)

**Import from a copy...** sits directly under **Save and export >**, because
it is the other end of **Save as...** in there. One writes the file, the other
drains it back.

Note the spelling: `...` and not `>`. Every `...` in this menu opens the
file browser and `>` means "this menu, with other rows in it". This
opens the file browser.

## 3. Pick the copy

The same picker *Open database...* uses, in a different purpose — same
listing, same keys, same Escape. What changes is the title and the
button, and that is deliberate: the two rows sit inches apart in the
menu and do opposite things to your session. **Opening replaces it.
Importing writes into it.**

![The import picker](img/merge-03-import-browser.png)

Arrow keys move, `Enter` or **Import** confirms, `..` goes up a level.

![The travel copy selected](img/merge-04-copy-selected.png)

## 4. Answer whatever could not be merged

This is a *reintegration* conflict, one of two things burl calls a
conflict — see [Resolve a write conflict](resolve-a-write-conflict.md#this-is-not-the-same-conflict-as-reintegration)
for the other, which arrives as a mark in the gutter rather than this
modal.

Most of a drain is silent. A block only one side changed takes that
side; a block both sides changed is merged character-region by
character-region within the line, so `(A) task` against `(A) task +tag`
and `(B) task` composes to `(B) task +tag` without asking you anything.

What cannot compose is queued, and **the merge does not stop for it**.
Your text stays exactly where it was and the incoming side is parked, so
the database is always in a state you can keep working in. The resolver
is a to-do list, not a modal you have to clear before burl will let you
back in — Escape leaves it and the queue waits. The menu (F10) shows
**Resolve conflicts (N)** while any are queued, and that reopens it.

![The conflict resolver](img/merge-05-resolver.png)

Three sides, and each one is a real thing rather than a label:

- **base** — the text at the moment the copy was published.
- **mine** — what is in this database right now.
- **theirs** — what the copy has.

`M` or **Keep mine** keeps your text and writes nothing. `T` or **Take
theirs** writes the incoming text over the block. Left/Right move
through a queue of more than one (so do Up/Down), and the count says how
many are left rather than how many arrived. `E` or **Edit...** opens the
three sides in an editor, for a block conflict, so you can compose the
answer yourself.

There is deliberately **no "keep both"**. Every shape of it burl could
offer — concatenate, interleave, mine-then-theirs — is a guess at an
ordering you are better placed to make in **Edit...**.

There is also no default answer bound to `Enter`. Both answers lose
something somebody wrote, and a resolver whose Enter key silently picks
one is the kind of affordance that gets pressed on the way past.

## 5. Done

Answering the last conflict closes the panel and puts you back in the
tree, with **Written on the road** now beside **Written at home**.

![After taking theirs](img/merge-06-theirs-taken.png)

## Draining the same copy twice

Supported, and the common case: you keep working on the laptop and drain
it again next week. burl diffs from *the state it last drained*, not
from the original fork point, so the second drain sees only what changed
since the first.

Draining a copy that has not moved is a friendly non-event — the picker
stays open and says which import consumed it and when.

## Checking whether an earlier drain lost notes

Suppose that on the laptop you made a new note, *Archive*, and moved
*Plan* under it, and *Plan* had children. Before this was fixed, draining
the laptop's file deleted every note under *Plan* at home, though home
and the laptop both still had them. The same happened in the other
direction, and through `burl-backend merge` and a `burl serve` upload
as well as the menu.

`burl-backend audit-drains` looks back over every drain your notebook
has recorded and names the notes lost that way:

    burl-backend audit-drains notes.burl

It opens the notebook read-only and changes nothing. Each drain gets one
line, and each lost note gets a line under its drain:

    drain 3c39dc3d  2026-10-31T07:38:11.927Z  copy ac7da1a0db13…  lost 3 note(s)
      01a190e50a2471d9868bd8954fbe2181  "Plan"  text kept in the tree before the drain; not in the notebook now
    drain ed5b0e81  2026-09-12T18:32:02.436Z  copy (none)  cannot be checked: the pre-import, copy and merged trees are no longer kept

To find a lost note, the audit compares three versions of the notebook
that every drain keeps: yours just before the drain, the copy's, and
yours just after. A note in the first two and missing from the third
was deleted by the drain, and no correct drain deletes a note both
sides had. "Text kept" means burl still holds that note's text in the
version from before the drain.

burl clears old versions out when it compacts a notebook, so in time a
drain's versions are gone. Such a drain is reported as **cannot be
checked**. That is not a clean result: it means nothing can be said
about that drain either way. When only the version from just after the
drain is gone, the audit still lists the notes both sides had that are
missing from the notebook now. Some of those may have been deleted on
purpose later, so the line says "deleted by the drain or since".

A drain is also reported as **cannot be checked** when one of its
versions holds a note burl cannot read. The line then names that note,
in the words burl uses for a damaged note everywhere else:

    drain 62e8a41c  2026-11-01T03:09:02.278Z  copy b4a4604552e2…  cannot be checked: note 5 "Second child" is stored in a form this burl cannot read

Its versions are still kept, so this is not the compaction case: the
drain may have lost notes, and nothing can say which. It counts as a
drain that may have lost notes.

The last line counts the drains in each state. The command exits `3`
when it finds a note that was, or may have been, lost, and `0`
otherwise. A "may have" drain gives `3` too, and an ordinary delete
made after it is enough to cause one: a note you deleted yourself, or
one a later drain's copy deleted. Read the lines before acting on it.

## What this cannot do yet

Named here rather than left to be discovered:

- **Attachments do not merge** (#60). Blocks and note fields do.
- **Rich-text spans are never auto-merged.** Spans are offsets into
  block text, and no text merge can reposition them honestly, so a block
  with formatting on either side queues instead. Resolving such a block
  as *theirs* takes theirs' text; if you want theirs' formatting too,
  take the side you want in the editor.
- **The menu has no dry run.** Nothing between picking the copy and the
  merge landing shows you what is in it. The preview exists in three
  places — `burl-backend report`, `Burl::Database#import_report`, and
  `burl_merge_report` over MCP, all below — but no screen in burl calls
  any of them yet. What you *can* do from here is undo a drain: an
  import is revertible, because the apply retains a history root before
  touching a row.
- **No git merge driver.** The `.burl`-to-`.burl` path is what exists.

## Asking what a drain would do

`Burl::Database#import_report` answers that, and answers it without
writing to either file — not a row, not a pin, not a byte. It returns
which notes would be created, deleted, moved, renamed, retitled or restyled,
and which would get changed guidance, a remark, or the archived flag set
or cleared;
which blocks would be added, removed, or merged; and — the part worth
asking for — how many blocks would **conflict**, before any of them is
queued.

    report = db.import_report("/media/usb/travel.burl")
    report.clean?          # nothing would need answering
    report.empty?          # nothing would change at all
    report.nothing_to_do   # already drained at exactly this state
    report.conflict_count

It refuses what a drain refuses, with the same message: previewing a
refusal has to *be* a refusal, or the preview is lying about the one
case where you most need the truth. And `nothing_to_do` comes back the
friendly way it does from a real drain, naming the import that consumed
the copy, rather than as an error.

It is not a second opinion about the merge. It runs the actual drain
against a throwaway copy of your database and reports what that drain
did, which is why it cannot disagree with the drain you run afterwards —
see the "dry run" section of `backend/src/burl/import.cr`. Running one
changes nothing about the drain that follows: report as often as you
like, then import.

## Driving it without the UI

The whole flow is scriptable, which is how the screenshots above are
produced. `burl-backend` is the headless end of it — seven verbs over the
same engine the menu drives, with no display and nothing to click:

    burl-backend report notes.burl travel.burl  # what a drain would do, writing nothing
    burl-backend merge notes.burl travel.burl   # do it
    burl-backend conflicts notes.burl           # the queue, all three sides of each row
    burl-backend resolve notes.burl 17 theirs   # retire one row
    burl-backend copies notes.burl              # copies this database has published
    burl-backend forget notes.burl COPY_ID      # release its pin, permanently
    burl-backend audit-drains notes.burl        # notes an earlier drain lost, writing nothing

**The exit code is the interface**, not the output: `0` when nothing is
waiting, `1` when a precondition refused (nothing was written, and the
reason is on stderr), and `2` when the command succeeded *and* conflicts
are waiting for a person. That third one is the whole reason there are
three — a drain that queued conflicts has not failed, and a script still
has to be able to tell it apart from one that did not:

    burl-backend report notes.burl travel.burl
    case $? in
      0) burl-backend merge notes.burl travel.burl ;;
      2) echo "somebody has to look at this one" ;;
      *) exit 1 ;;
    esac

stdout carries the answer and nothing else — refusals and usage go to
stderr — so `burl-backend conflicts notes.burl | grep theirs` works.

Underneath, the library verbs are `Burl::Database#import_report`,
`#import_from!`, `#pending_conflicts` and `#resolve_conflict!`.

### From an assistant

An assistant has two routes, and they differ.

**Through `burl-mcp`** it can read the report and the queue and write neither:

- `burl_merge_report` — hand it the path to a copy this database
  published and it answers what draining it would change, which blocks
  would conflict, and whether the copy has moved at all. It writes
  nothing, and a `.burl` that is *not* a copy of this database is
  refused rather than read.
- `burl_conflict_list` — the queue a past drain left behind, with base,
  mine and theirs as text.

There is deliberately no MCP tool that drains a copy or answers a
conflict. Both answers to a conflict discard something somebody wrote,
which is the same reason the resolver above binds neither of them to
`Enter`.

**With a shell** it can run `burl-backend merge` and `burl-backend
resolve` from the section above, which do both. Ask it to run
`burl-backend report` first and to leave the conflicts it queues for you.

`burl_conflict_list` reads **this** queue only. Lines that two writers
changed at once on one open file are a different mechanism in a
different table, and it reports `count: 0` about them — correctly, and
misleadingly enough that #365 was filed off exactly that. Those are
`burl_write_conflict_list`; see
[Resolve a write conflict](resolve-a-write-conflict.md#driving-it-without-the-ui).

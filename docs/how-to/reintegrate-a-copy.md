# How to reintegrate a copy

Take a `.burl` you published, worked on somewhere else, and want back —
and drain its changes into the database you are sitting in front of.

This is ticket #149. The engine is [ADR-0026](../adr/0026-merkle-roots-are-named-roots-with-lifecycles.md)
and `backend/src/burl/import.cr`; what follows is the part you touch.

## Before you start: what makes a file importable

Not any `.burl`. Reintegration works on a **published copy of this
database** — a file burl itself produced with *File > Save a copy...*,
which stamps both files with a shared lineage id and a fork point.

That stamp is the whole precondition. Without it there is no agreed
common ancestor, and a three-way merge with a guessed base is worse than
no merge at all: it reads every change either side made since the guess
as a change to be applied, in both directions. burl refuses rather than
guessing, and says which reason:

| refusal | what it means |
|---|---|
| not a copy of this lineage | the file carries no fork pin, or one from a different database |
| already consumed at this state | you drained this copy and nothing has changed on it since |
| the source is a newer schema | the copy came from a later burl than this binary |

A refusal leaves the picker open with the reason on its hint line, so
the next move is picking a different file out of the list you are
already looking at.

## 1. Where you are starting

Home, before anything is drained. Two notes here matter: **Old idea**,
which both sides have edited, and **Written at home**, which only this
side has.

![The tree before importing](img/merge-01-home.png)

## 2. Open the system menu

`F10`, or the `menu` button at the far left of the footer.

![The system menu, with Import from a copy](img/merge-02-file-menu.png)

**Import from a copy...** sits directly under **Save a copy...**,
because it is the other end of it. One publishes the file, the other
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

Most of a drain is silent. A block only one side changed takes that
side; a block both sides changed is merged character-region by
character-region within the line, so `(A) task` against `(A) task +tag`
and `(B) task` composes to `(B) task +tag` without asking you anything.

What cannot compose is queued, and **the merge does not stop for it**.
Your text stays exactly where it was and the incoming side is parked, so
the database is always in a state you can keep working in. The resolver
is a to-do list, not a modal you have to clear before burl will let you
back in — Escape leaves it and the queue waits.

![The conflict resolver](img/merge-05-resolver.png)

Three sides, and each one is a real thing rather than a label:

- **base** — the text at the moment the copy was published.
- **mine** — what is in this database right now.
- **theirs** — what the copy has.

`M` or **Keep mine** keeps your text and writes nothing. `T` or **Take
theirs** writes the incoming text over the block. Left/Right move
through a queue of more than one, and the count says how many are left
rather than how many arrived.

There is deliberately **no "keep both"**. Every shape of it burl could
offer — concatenate, interleave, mine-then-theirs — is a guess at an
ordering you are better placed to make by taking one side and editing
it. The body editor is right there.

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

## What this cannot do yet

Named here rather than left to be discovered:

- **Attachments do not merge** (#60). Blocks and note fields do.
- **Rich-text spans are never auto-merged.** Spans are offsets into
  block text, and no text merge can reposition them honestly, so a block
  with formatting on either side queues instead. Resolving such a block
  as *theirs* takes theirs' text; if you want theirs' formatting too,
  take the side you want in the editor.
- **The menu has no dry run.** Nothing between picking the copy and the
  merge landing shows you what is in it — the preview exists
  (`Burl::Database#import_report`, and `burl_merge_report` over MCP,
  below) but no screen in burl calls it yet. What you *can* do from here
  is undo one: an import is revertible, because the apply retains a
  history root before touching a row.
- **No git merge driver.** The `.burl`-to-`.burl` path is what exists.

## Driving it without the UI

The whole flow is scriptable, which is how the screenshots above are
produced — see `Burl::Database#import_report` (what a drain *would* do),
`#import_from!`, `#pending_conflicts` and `#resolve_conflict!`. There is
a playground in the repo root:

    crystal run play.cr -- fork     # publish a copy and diverge both sides
    crystal run play.cr -- merge    # drain it back and report the queue

### From an assistant

`burl-mcp` ([ADR-0015](../adr/0015-mcp-server-and-two-writer-burl.md))
exposes the two **reads** and neither write:

- `burl_merge_report` — hand it the path to a copy this database
  published and it answers what draining it would change, which blocks
  would conflict, and whether the copy has moved at all. It writes
  nothing, and a `.burl` that is *not* a copy of this database is
  refused rather than read.
- `burl_conflict_list` — the queue a past drain left behind, with base,
  mine and theirs as text.

There is deliberately no tool that drains a copy or answers a conflict.
Both answers to a conflict discard something somebody wrote, which is
the same reason the resolver above binds neither of them to `Enter`;
that decision stays with the person looking at the screen.

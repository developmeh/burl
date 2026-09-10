# 0041. An aggregate is addressed by a reference, never by a row

## Status

**Proposed — 2026-09-10.** Tickets
[#495](https://todo.sr.ht/~ninjapanzer/burl/495) and
[#442](https://todo.sr.ht/~ninjapanzer/burl/442), inside the search
programme [#490](https://todo.sr.ht/~ninjapanzer/burl/490). The
decisions here that were Paul's were made before this was written and
are recorded as his: that results are a virtual note reached through a
reference in the CONTEXT pane, rendered in the main pane with the lens
control applying to it, and that `Mode::Tasks` is unified with it (note
81 §3, 2026-09-07); and that the virtual note accepts both the tick and
the quadrant drag (#442, 2026-09-08). Note 81 §4 says in as many words
that the argument in §1 below *will be re-litigated unless it is written
into an ADR*. This is that ADR.

One question this document deliberately does not answer is in §5:
where a *smart view* lives in the tree is
[#500](https://todo.sr.ht/~ninjapanzer/burl/500)'s and Paul's, and this
ADR's job there is to give the question its vocabulary, not its answer.

## Context

burl renders a tree of notes. Every note is a row in `notes`, every row
is a place in that tree, and everything the app can do to a note —
rename, delete, indent, reparent, sync, hash, drain, resolve — assumes
exactly that. `App#sync_body_to_selection!` is the one place that keeps
the body pane showing the selected row, and the render rules keyed to
the `body` region assert an editor is in it.

The top-level task list (#180) is not a note. It is every todo.txt
line in the file, in one place, filterable by tag. #180 considered
three shapes for it and argued at length against two:

- **A synthetic tree row** spreads: every verb hanging off a tree row
  needs a guard whose only content is "…unless it is the fake row", a
  dozen call sites carrying a constraint the database should enforce
  in one.
- **A note materialised into `notes`** stops being a view: "a virtual
  entry … becomes a thing to migrate, to hash, to sync (#149), and a
  thing that can disagree with the tasks it is a view of."
- **A pane replacing what the body shows** breaks the invariant that
  the body pane *is* the view of the selection, and the `body`-keyed
  render rules would have to learn about a pane with no editor in it.

#180 chose the cheapest remaining shape — a mode that replaces the
outline column, like Find — and made the list read-only, because "an
editable aggregate has to answer what happens when the note and the
aggregate disagree about a line."

Then #442 asked, in Paul's words, that "the tasks master list should
display as a note and have the same lenses" — list, matrix, calendar —
and the literal reading ran straight into #180's first two objections.
The ticket could not resolve the contradiction while "display as a
note" meant "be a row". Search (note 81) then arrived needing the same
thing for a different result set: hits are a document that survives a
jump, rendered in the main pane, viewed through the lenses, and it too
must never be a row.

## Decision

**An aggregate is a rendering of a result, addressed by a handle
somebody is holding, and never by a tree position.** Five parts.

### 1. The reference dissolves #180's identity objections

Both of #180's arguments against "display as a note" are about
*identity*: becoming a row with an id, a place in the tree, and sync
obligations. Neither is about *rendering*. The reference-in-CONTEXT
model separates the two.

A `VirtualNote` (`ui/src/burl_ui/virtual_note.cr`) is a title, the
lines a result found, and for every line the address it was read
from. A `Reference` is a session handle over one: created by an act
(opening the task list, running a search), listed in the CONTEXT pane
(#497), explicitly removed — like an attachment. The aggregate is
reached *through the handle*, so:

- **it never needs a row.** Nothing in `notes` names it, so there is
  no id, no `parent_id`, no `sort_key`, and no migration.
- **it never syncs.** It is not in the merkle tree because it is not
  in any table; a drain and a serve session never see it.
- **no tree verb can reach it.** It is not in the tree, so rename,
  delete, indent, reparent and the right-click menu have nothing to
  guard: the guard #180 feared in a dozen places is the absence of a
  row, enforced by there being no row.

That is the load-bearing idea. It is written here rather than in a
header comment because the previous two attempts to argue it (in
`app_tasks.cr` and in #442's body) were each re-opened within a week.

### 2. The pane objection is answered by a third state, not a fake row

#180's third objection — the one note 81 §4 is silent on — is about an
invariant, not identity. The answer is that the body pane has always
had two states, a selected note and nothing (`app_empty_state.cr`
needed a region of its own precisely because a body-shaped rectangle
with no editor had nowhere honest to be declared), and a held reference
is a **third state of the pane**, tested before `@body_note_id`.

- The tree selection is untouched. `App#sync_body_to_selection!` keeps
  doing exactly what it does — loading the selected note's buffer —
  and the reference is drawn *instead of* that buffer while it is
  held. Releasing the reference shows the selection again without a
  reload, because the buffer never went anywhere.
- The manifest declares the pane as `body.results` (note 81 §11 item
  10) on those frames and not as `body`, so a `body`-keyed rule that
  asserts an editor is never asked about a frame with none. What the
  pane shows is a manifest field a `.rules` file can assert by name.
- `Mode::Tasks` no longer takes the outline column. Ctrl+T opens a
  reference and holds it; the outline column goes back to being the
  tree, which is what "display as a note" asked for.

### 3. A lens is a rendering of a document, so the aggregate gets all three for the price of one

ADR-0033 made a view a *rendering* of a todo.txt document and never a
write to it. The list, matrix (`#matrix_lines`) and calendar
(`#calendar_lines`) producers each take a source string. A
`VirtualNote#source` is a todo.txt document — one line per task, no
blank lines — so the three lenses draw the aggregate through the same
dispatch a real note uses, and #442's "same lenses" is one branch, not
three ports.

The **no blank lines** property is load-bearing rather than tidy: the
matrix and calendar address a task by its index in `Todotxt.parse`
order, which drops blanks, and with none to drop that index is the
index into the address table. `virtual_note_spec.cr` pins the
equality.

The calendar arm renders through #374's surface exactly as it stands.
#478 records Paul's verdict that this calendar "doesn't display any
useful data" and wants a complete revision; the aggregate inherits that
verdict and does not answer it. A reader diagnosing the aggregate's
calendar is diagnosing #478.

### 4. The aggregate writes, through the address, and the address carries the text

Paul retired #180's read-only on 2026-09-08: the virtual note accepts
the tick (#176) and the quadrant drag (#325). #180's technical
objection — the note and the aggregate can disagree about a line — is
answered by making the disagreement *detectable* rather than by
pretending it cannot happen.

Every line of a virtual note carries a `TaskWrite::Address`:
`{note_id, line, text}`, the third being the exact bytes the view
showed. A write (`Burl::TaskWrite`) reads the note *now* with its hash,
checks the addressed line still says what was read, rewrites that one
line, and hands the whole body to `Notes#merge_body` against the blocks
the hash names — the same read-verify-merge shape `burl-mcp`'s task
tools have used since #356, and never a write to a buffer the app is
not holding.

- **Stale is a refusal and a rescan**, never a guess. A line that
  moved but is still unique in its note is found by its text (search
  hits re-resolve the same way, #491); a line that was edited, deleted,
  or is one of two identical lines answers `Stale`, nothing is written,
  and the reference re-runs its source.
- **The drag is the reason for the text guard.** A tick through a
  stale `{note_id, line}` completes the wrong task; a drag rewrites the
  wrong task's `ike:` pair. Both are one line, but #442 was right to
  single the drag out, and the guard is the same for both.
- **A write to the note on screen reloads the screen.** If the
  addressed note is the one loaded in `@body_editor`, the pane is
  reloaded through ADR-0015's path after the write, so the open buffer
  is not left describing text the file no longer has.
- **The write goes where the line lives.** The aggregate never holds a
  copy: after every write the reference re-runs its source, which is
  the only way the list can be true.

### 5. The persisted thing is a source, and a reference takes a result

Note 81 §3 decided references are **session-only**: no schema, no
migration, no merkle question, no conflict semantics. That holds. On
2026-09-10 Paul put *smart views* (#26) into the programme with both
storages — a saved filter set that is committed, travels with the
`.burl`, and is removed only by explicit delete (#500). Those two
decisions are compatible because they are about different objects:

| object | what it is | lifetime |
|---|---|---|
| `VirtualNote::Source` | the query, as a value — a `TaskSource` is a tag filter; a search source is #491's filter set | a smart view stores exactly this |
| `VirtualNote::Reference` | a handle over a *result* the source produced, plus a lens | the session |
| `VirtualNote` | the rendering: lines and their addresses | rebuilt on every change |

**A reference takes a result, not a query.** That is what keeps the
reference type out of #491's query model, and it is what gives #500 a
clean seam: a smart view is a persisted `Source`, opened into a
`Reference` on demand and never materialised — "like real sql views".
It is deliberately *not* a `VirtualNote` that grew a `saved` flag, and
the aggregate's own argument in §1 is untouched by whatever #500
decides.

What #500 has to decide, and this ADR gives it the words for: **the
aggregate is a rendering of a result and must not be a row; a smart
view is a stored query, and whether a stored query is a row is a
different question with different sync consequences.** #180's "never a
notes row" is an argument about renderings. It does not, on its own,
settle where a query lives.

### 6. Amendment, 2026-09-10 (#500): a smart view is a row, and one method hides it

§5 left #500 the question of where a stored query lives, with #180's
"never a `notes` row" standing as an argument to answer rather than a
closed door. Paul answered it on 2026-09-10, in two parts that decide
the shape between them: the persisted thing is **the filter alone**
(sort and grouping are per-machine view memory, on `notes.view`'s side
of [0040](0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md)
§1's line), and **each clause is its own addressable content, so a
conflict is per clause** — two people editing different clauses of one
view merge with no decision, a clause changed on both sides queues for
a person, and nothing is ever composed silently.

Two storages were priced against that: a note-kind row hidden from
selection, and an own object carried as a root field the way settings
are. The clause rule decided it. A clause that is its own addressable
content **is a block** — a `stable_id`, a fractional ordinal that
converges between offline devices by the mechanism sibling order
already uses, the drain's tiers, a `merge_conflicts` row with a real
`block_stable_id`, the resolver, GC roots, checkout and serve — and
`blocks.note_id` is `NOT NULL REFERENCES notes`, so a root-field object
cannot own blocks without a second implementation of them. The settings
precedent turned out to be storage-only: `import.cr` carries no
settings drain at all, so that path's merge would have been greenfield
on top.

**So a smart view is a `notes` row of `format = 'view'`** — `format`
rather than a new column because `format` is already in `burl-note-v3`,
in the drain's scalar fields and in the checkout's columns, so the row
travels *as a view* today, where a column would have needed the #169
note-tag rehash — **and the aggregate of §1 is still never a row.** The
two are different things: the aggregate is a rendering of a result, and
a smart view is a stored query, `Burl::SmartView`'s one-clause-per-line
grammar in the file's own `key:value` shape. #180's objection to a row
the tree verbs can reach is answered by the row never being handed to
the tree: **`Notes#all` is the one method every selection surface,
export and listing reads through, and it excludes the format**; the two
travellers, checkout and the drain's link sync, ask for views by name
with `including_views: true`. `Note::FORMATS` stays the settable five so
nothing can switch a note into a view; the FTS triggers skip the format
so Find never offers one; `#count` and the row cap count views and say
so. The deferred cost, stated: a later `SELECT FROM notes` that does not
read through `#all` inherits the rule by convention, and the failure
when one forgets is a view appearing as a note somewhere with nothing
to say it is wrong.

Inside a clause the drain's second tier does not run: `find:burl`
against `find:burl notes` composes to a query nobody typed, and it
parses, so a parse check would not catch it. `Import#merge_blocks` skips
Diff3 for the format, on the rich-spans carve-out's reasoning, and
`smart_view_import_spec.cr` builds the collision. `Edited` is refused on
a clause conflict: Paul asked for a smart-view editor rather than a text
box, and that is its own piece.

## Consequences

**`app_tasks.cr`'s header comment is superseded** by §1 and §2 of this
document; the file keeps its per-tag chip machinery and loses the
outline-column panel. The chips draw in the virtual note's header in
the main pane for this wave and move into `context.filters` under
#497, which note 81 §3 already decided is where filters live.

**Goldens move.** Every `tasks-*` scenario is a main-pane frame now,
with the tree beside it rather than replaced.

**The MCP task tools and `TaskWrite` carry one recipe twice.**
`mcp/tools.cr`'s `#task_complete` and `#merge_task_body` are the
original; `TaskWrite` is the same read-verify-merge as a class the UI
can call, plus the text-verified address the MCP path does not have.
Folding the two is #502's, and was raised rather than done here.

**`TaskWrite` stamps both dates on completion, and the MCP path
does not -- but not for the reason first reported.** This lane reported
that gap against ADR-0031 rule 3, and rule 3 scopes its uuid inference
to `#toggle_todo!` by name, so on rule 3 the MCP path is conformant.
What binds it is rule 1, and ADR-0031 never named the MCP server as a
writer at all; its 2026-09-10 amendment ("The second writer") now
does, states that rules 1, 2 and 4 bind that path and rule 3 does not,
and records that the fix rides with #502's fold. `TaskWrite` reads the
id only when told it may (`infer_creation`), so the render harness's
`TODAY_OVERRIDE` beats the inference here exactly as it does in
`#toggle_todo!`.

**A `Stale` write is visible.** The virtual note's header says the line
moved and the list re-reads; nothing is written silently and nothing is
written to the wrong line.

**A write from the aggregate has no undo.** The note on screen edits
through `TextEditor` and its undo stack; the aggregate writes through
`Notes#merge_body`, which has none. A tick is undone by ticking again
and a drag by dragging back, which is what the MCP tools have always
offered and no worse; a shared undo across notes is a decision this
ADR does not make.

**What this ADR does not decide:** the SEARCHES section and the
reference row (#497); the drawer (#496); the smart-view editor that
edits a clause and resolves a clause conflict (its own piece, after
#500); and #478's revision of the calendar. §6 records what #500
decided.

## Alternatives considered

**A synthetic tree row.** Rejected by #180 and still rejected: the
guard spreads to every tree verb. See §1.

**A `notes` row for the aggregate.** Rejected by #180 and still
rejected: it migrates, hashes, syncs, and disagrees with what it views.
See §1 — and note that §5 leaves the *different* question of a row for
a stored query open.

**A lens switch on the outline-column panel** — #442's own "buildable
core". Rejected because note 81 §3 decided the aggregate renders in the
main pane, and because two surfaces for one list is the shape this
document exists to avoid.

**Keeping the aggregate read-only.** #180's choice, retired by Paul on
2026-09-08. The technical objection is answered in §4; the design
argument was his to make.

**A `VirtualNote` with a `saved` flag** for smart views. Rejected in
§5: it would put the aggregate's identity argument back in play for a
thing that has to travel.

**Writing through the loaded buffer** by navigating to the note first.
Rejected: it changes the selection as a side effect of a click, cannot
address a note that is not loaded without loading it, and would make
the drag a navigation. The MCP tools already had the right shape.

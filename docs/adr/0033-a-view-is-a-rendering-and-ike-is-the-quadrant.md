# 0033. A view is a rendering, and `ike:` is the quadrant

## Status

Accepted — 2026-09-03.

Filed as #325 out of a design conversation the same day, and settled
there rather than during the build: the key, the four values, the
lossiness, the persistence and the drag surface were all decided before
a line was written, with two proposals explicitly withdrawn along the
way. Inherits 0016's standing rule ("a fact stored twice is a fact that
can disagree with itself") and sits beside 0032, which reads a different
fact off the same lines.

## Context

burl renders a `todotxt` note as a list of tasks, one line at a time,
top to bottom, in the order the file gives them. That is the only
rendering the format has ever had here, and for a checklist it is the
right one.

It is not the only useful *arrangement* of the same lines. The
Eisenhower matrix — four quadrants over two axes, urgent against
important — answers a question a list cannot: not "what is on the list"
but "what does my load look like right now". Same tasks, different
picture.

Three things made that awkward to add, and each has a wrong answer that
looks reasonable.

**A matrix is not a format.** `notes.format` says how a body is *read*:
todo.txt lines, markdown, rich text, a source file. A sixth value called
`matrix` would have made every reader in the tree learn a new word --
`Burl::Tasks`, `burl-mcp`'s eleven task tools, the HTML and Markdown
exporters, the aggregate panel, the CONTEXT column's counts -- for a
note that is still, in every respect any of them cares about, a
todo.txt file.

**Membership has to live somewhere.** A quadrant is a fact about a
*task*, and burl's standing rule is that nothing may be kept about a
line that is not materialisable from the text itself. So the quadrant is
in the text or it does not exist. todo.txt already has the slot:
`key:value` pairs, an open extension the format defines and every tool
round-trips.

**And the choice of view has to survive lunch.** #296 made
show/hide-completed session state, deliberately, and said so: a filter
is cheap to re-apply and forgetting it is no worse than a fresh window.
A view is not that. Somebody who arranges a day as a matrix expects to
find a matrix there tomorrow.

## Decision

**A todotxt note gains an alternative *view*, chosen per note and stored
on the note; the quadrant lives in each line's `ike:` pair and nowhere
else; and the view is a rendering that never writes the text.**

Seven parts. Most of them are one sentence; the two that took the
conversation are the key and the lossiness.

### 1. The key is `ike:`, after "I Like Ike"

Dwight Eisenhower's 1952 campaign slogan. It is simultaneously the
explanation and the mnemonic: **the slogan tells you what the key is
called, and the key tells you which matrix this is.**

    (A) Ship the release due:2026-09-04 ike:do
    (A) Write the ADR ike:schedule
    (C) Answer the survey ike:delegate
    (C) Tidy the bench dir ike:drop

The four values are the four actions, and **the values carry the
meaning** -- which is the property that makes a three-letter key
affordable. `ike:schedule` reads perfectly well without knowing who Ike
was, in a way `ike:2` would not, so the key is only a namespace. It also
fits burl's existing family on length: the keys in real use are `due`,
`rec`, `id` and `tkt`, all two or three characters.

Rejected, with reasons, so they are not re-proposed:

- **`q:`** — a single letter is the most likely key some other todo.txt
  tool has already claimed, and it is the odd one out in a family of
  pronounceable words.
- **`quad:`** — the runner-up and a real candidate: "quadrant" is the
  term both traditions use (Eisenhower's matrix, and Covey's Time
  Management Matrix, which numbers them Quadrant I–IV). Lost on length
  and on charm.
- **`eis:`** — undecodable in a raw file and not funny enough to earn
  it.
- **`q:1`..`q:4`** — needs a legend, which is exactly what the text
  being the data is supposed to make unnecessary.

**`drop`, not `delete`.** Eisenhower's fourth quadrant is canonically
*Delete*. burl has real delete verbs — `burl_note_delete`,
`burl_task_delete`, `Notes#delete` — and a value spelled `delete` next
to them would be ambiguous in review and in conversation ("did you
delete it, or quadrant-delete it?"). `drop` means the same and cannot be
mistaken for an operation.

**The accepted cost** is that `ike:` is opaque to somebody else reading
the raw file. That is a person who would ask, and this paragraph is the
answer.

### 2. The pair *is* the quadrant

Not derived from `priority` and `due:` with the pair as an override.
That was proposed and rejected: two encodings that can disagree is
precisely the failure 0016 and #291 were careful to avoid, and one of
them would have had to win silently.

So **`priority` and `due:` stay independent of the quadrant, and nothing
may ever sync them.** `(A) Tidy the bench dir ike:drop` is not a
contradiction: priority is ordering, the quadrant is triage, and a task
can be the most important thing on a list you have decided not to do.

### 3. The view shows only assigned tasks, and is deliberately lossy

A task with no `ike:` pair is not drawn in the matrix. It is not hidden,
lost or queued: it is in the note, in the editing view, in the counts in
the CONTEXT column, and in every export. The view simply does not place
it, because it has not been told where.

**An unsorted tray was proposed and withdrawn**, and the withdrawal is
load-bearing rather than a simplification. With it, the grid would have
had a fifth region that is not a quadrant, a drag that starts outside
the matrix and ends inside it, a hit test against a tray, and an answer
to "what happens if you drop it in the gap". Without it, *every
draggable thing is already in a quadrant and every drop target is a
quadrant*, so none of those questions exist. That is a real
simplification and it came from removing a feature.

Nothing should later "fix" the lossiness by adding the tray back.

### 4. Assignment is caret-scoped and happens in the CONTEXT pane

Two gestures, two jobs, two modes. You **assign** while reading or
editing a line — one task at a time, in the column that already holds
per-task controls — and you **arrange** once you are looking at the
matrix. Neither mode has to do the other's job.

This fits what the CONTEXT column already is: #178's TODO section is
caret-scoped and carries PRIORITY, DUE, PROJECT, CONTEXT and PAIRS, and
`TODO_TAG_REMOVE_LABEL = "REMOVE"` is already the name for taking
something off a line. Unassigning is that gesture, not a new one.

### 5. Nesting is irrelevant here

0032 reads a todo.txt note's indentation as a parent/child relation.
This view ignores it: one item at a time, a dragged parent takes nothing
with it, and **a parent in one quadrant with its child in another is a
legal and expected state** — a subtask can be urgent when its parent is
not.

The two readings answer different questions about the same lines —
"what depends on what" and "what does my load look like" — and they do
not have to agree. Nothing should later cascade a quadrant down a
subtree.

### 6. Grouping is visual; the file never moves

No line is reordered. Rewriting the buffer to group by quadrant would
move nearly every line on the first render, re-mint a block id per line
(#306 measured a whole-note write minting one object per line), and make
a merge with a published copy noisy — for no gain at all, because the
pair already says which quadrant a line is in.

### 7. The view is stored on the note, in `notes.view`

A nullable TEXT column: `NULL` for the format's own rendering,
`'matrix'` for this one, no CHECK. `Burl::Migrate#to_v14` adds it.

**The derive-it proposal is withdrawn.** #325 first suggested that "a
note whose lines carry the pair *is* a matrix note", so availability and
default would fall out of the content. That solves a problem which stops
existing once the choice is stored, and it has a real cost: the *first*
assignment would silently flip the whole note's rendering. A stored view
is also more honest — the person chose it.

**And it does not breach the standing rule**, which is worth stating
precisely because it looks like it might. The rule forbids meta content
about a **row or line** that is not materialisable from the text. A view
preference is about the **note**, and `notes` already stores note-level
presentation exactly this way: `format`, `extension`, `icon`,
`sort_key`, `rich_spans`. The per-line rule is untouched — the quadrant
still lives in the line's pair and nowhere else.

**The column is outside the content hash**, and therefore outside
`notes_set_updated_at`'s `UPDATE OF` list. Those two lists have always
named the same columns; this is the first to sit outside both, and the
reason is what a drain is for. Two files whose only difference is that
one of them is looking at the matrix have not disagreed about anything a
merge could resolve, and every answer to that non-conflict is somebody
else's screen changing under them. For the same reason, toggling a view
does not move `updated_at`: reading a note differently is not editing
it.

## Consequences

**A view works on any todo.txt file**, which was the point. There is
nothing in a `.burl` that a matrix needs and a plain `todo.txt` on disk
lacks — the pairs are in the text, and the only thing the database holds
is which view somebody last chose. A file that arrives with `ike:` pairs
already on it opens as a matrix the moment it is switched, with no
adoption step.

**Every existing `.burl` pays one whole-file save** on first open with
this build, as it does for any additive DDL: `Database.open` runs
`database.save if Migrate.run(...)` and 0011's lean ZIP tail has to be
rebuilt by anything that grows the file. Unlike v9 and v13, the write
itself is O(1) — a bare `ALTER TABLE ADD COLUMN`, no table rebuild and
no FTS reindex — because this column joins neither the trigger nor the
hash.

**The migration number was not fought over, and that is worth
recording.** #325 was filed predicting a collision: master was at 12 and
the shader lineage was already at 13, so this feature's step would have
been a second `#to_v13` — the identical clash that cost a renumber on
2026-09-02, and which merges *cleanly* because only the prose conflicts.
The ticket listed three ways out. The one that happened is the one the
shader work had recommended independently: ADR-0023 landed on master
first, there was one lineage again, and 14 was free.

**An unknown view opens in the format's own rendering** rather than
refusing. The column carries no CHECK for that reason: a `.burl` written
by a build with one more view than this one must still open on this one,
which is a much better failure than a file that cannot be read.

**`Burl::Ike.of` tolerates a value it does not know and
`Burl::Ike.assign` refuses to write one.** The asymmetry is deliberate.
Reading somebody else's `ike:someday` and *creating* one are different
acts; without the refusal, the tolerance would become a way to invent a
fifth quadrant by accident.

**A token too wide for its column is truncated in this view**, which is
the one place burl departs from the wrapper's usual rule that an
over-long word overflows. Everywhere else the thing to the right of an
overflow is the pane's edge; here it is a second column, and two tasks
printed on top of each other cannot be read at all.

**What this ADR does not decide.** Pulling tasks in from *other*
todo.txt files is explicitly out of scope: it needs a source set, which
is the same machinery #323's phase 2 wants, and it is worth knowing it
is coming rather than building it now. A "sorted by priority" view and a
"grouped by `+project`" view are the obvious next producers and need no
decision this one has not already made — they store nothing, read the
same text, and would take the same column.

## Alternatives considered

**A sixth `notes.format`.** Rejected in the Context above: every reader
of a task would have had to learn a word that changes nothing about how
the body is read.

**Deriving the view from the content.** Withdrawn in the conversation —
see part 7. It made the first assignment a silent, whole-note event.

**Deriving the quadrant from `priority` and `due:`.** Rejected in the
conversation — see part 2. Two encodings, one silent winner.

**An unsorted tray for unassigned tasks.** Proposed and withdrawn — see
part 3. It is the feature whose removal made the drag surface uniform.

**Session state for the view, like #296's filter.** Rejected: a filter
is cheap to re-apply and a view is not, and "Paul had this as a matrix
on Tuesday" is a fact about the note rather than about a line, which is
the distinction the standing rule actually draws.

**A CHECK constraint on `notes.view`.** Rejected: it would make a
forward-written file unopenable rather than merely unfamiliar. See
Consequences.

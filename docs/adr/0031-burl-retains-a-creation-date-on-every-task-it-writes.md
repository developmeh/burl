# 0031. burl retains a creation date on every task it writes

## Status

Accepted — 2026-09-02.

Extends the `todotxt` shard rather than changing it: the shard conforms
to the format and picks no dates, and this is burl's own rule on top.
Grew out of #287 (closed invalid) and #288's record of the spec
contradicting itself; implemented by #289, amended by #292 (rule 3's
second reason withdrawn, rule 2's own coin toss fixed, and the markdown
grammar's adoption ruled on) and by #309 (what the markdown reading
view draws of an adopted line), and on 2026-09-10 by #490/#495 (the MCP
server is a second writer this file never named; which rules bind it),
and on 2026-09-13 by #522 (a marker carries the dates the parser
requires, which supersedes #284/#292's rule about the `x`; and adoption
reaches a prose `x` without eating it).
`CONFORMANCE.md` deliberately says none of this — see "Where this is
written down".

## Context

todo.txt makes the creation date optional. That is settled and it was
expensive to settle: the format's `description.svg` says the creation
date "must be specified if completion date is", and the README's prose
gives `x 2011-03-03 Call Mom` as its worked example of a valid completed
task while marking the completion date "(required)" against the creation
date "(optional)". The two documents disagree; upstream
todotxt/todo.txt#70 has been open since January 2022 with no maintainer
ruling; and `todo.txt-cli`, the reference implementation, writes
`x 2022-10-30 test issue 70` — the shape the diagram forbids. #288
records all of that, and the shard follows the prose.

So `#completed` emits no creation date a line did not already have, and
that is correct of a library whose contract is
`parse_line(s).to_line == s`.

**burl is not a library, and it wants the date.** A completion date says
a task ended; a creation date says it had been sitting there four weeks,
which is the question people actually ask of a task list. Before this
ADR burl wrote none, anywhere: not `#toggle_todo!`, not
`burl_task_create`. Every task in every `.burl` was undated unless
somebody typed the date by hand.

**And the metadata cannot supply it after the fact.** `blocks` gives
every line a row and a `UUID.v7` `stable_id` whose first 48 bits are a
millisecond timestamp — on `burl.burl` those spread across ten real
days, so it looks recoverable. It is not, in general:
`Blocks#replace_all` re-mints `stable_id` on every text change, which
`blocks.cr:437` states as the identity rule ("a changed line becomes a
different block in the same slot ... `stable_id` is what a block *is*").
The id therefore dates the line's last *edit*. The fatal case is the one
that matters most: **ticking a box rewrites the line**, so completing a
task is the exact act that destroys the timestamp a backfill would want
to read.

That is what forces the rule to sit at creation rather than anywhere
later.

## Decision

**burl retains a creation date on every task line it writes.**

Four parts, and the boundaries are the load-bearing half:

1. **Completion requires creation, in burl.** A line burl completes
   carries both dates. This aligns burl with the diagram's rule while
   the shard follows the prose, and the two do not conflict because one
   is policy and the other is conformance.

2. **New items are stamped `now`.** A line with no block `stable_id` has
   never been seen before, so there is nothing to infer and the clock is
   exactly right.

3. **Legacy items are inferred from the uuid, and only `#toggle_todo!`
   does it.** A line that has a `stable_id` and no creation date takes
   the v7 timestamp off that id -- but the backfill fires on one
   gesture, ticking the box, not on "the line was edited" in general.
   Editing a legacy line's text and leaving the editor does **not**
   backfill it. `#toggle_todo!` is where the read belongs on its own
   merits: the gesture is discrete, names one line, and is itself the
   write that destroys the uuid the inference needs, so it has to
   happen there or nowhere. For a task typed and never edited the id
   still gives its creation; for one edited before it was completed, it
   gives the last edit, which is wrong but bounded, and strictly better
   than stamping today on a task from three weeks ago. It must be read
   **before** the write that re-mints the id.

   *(The 2026-09-02 amendment below withdraws the second reason this
   clause used to give -- that the question was unanswerable -- and
   keeps the decision.)*

4. **Only on a write, and a paste into the editor is one.** Create,
   complete, edit, toggle, and a block of text pasted into the body
   editor all get stamped with today, the same as anything typed there
   -- the editor cannot tell a paste from typing, since both leave the
   new rows with a nil `line_id`, the same signal rule 2 already reads
   as "never seen before". What is actually exempt is a whole-body
   replace that never passes through a buffer at all: import, a
   checkout, `burl_note_set_body`. Those reach `Notes#set_body`
   directly, so no call site here can even see them happen, let alone
   decide whether to stamp. Never on a line burl merely read.

That last boundary is the one that keeps this honest. Stamping on save
would rewrite lines nobody touched: open a todo.txt somebody else
maintains, edit one unrelated line, and forty tasks acquire today's
date, each claiming to have been created today. The shard's README calls
that worse than not being able to edit the file at all, and it would
break `parse_line(s).to_line == s` at the file level even though every
individual line still round-trips.

## What it buys, beyond the date itself

**The complete/reopen cycle becomes an identity again.** Measured:

    2026-09-02 Buy milk @errands                  stamped at creation
    x 2026-09-03 2026-09-02 Buy milk @errands     complete
    2026-09-02 Buy milk @errands                  reopen -- byte-identical
    x 2026-09-04 2026-09-02 Buy milk @errands     recomplete, fresh date

`#reopened` clears the marker and the completion date and leaves the
creation date, so reopening restores exactly the line that was there.
Without the rule the same cycle is also an identity, but only because
both dates vanish — and the intermediate state is a completed task
nobody can date.

This is worth stating because the obvious alternative gets it backwards.
An earlier draft of #287 had `#completed` fill in a missing creation
date from the completion date. That broke the round trip over the whole
corpus — `Buy milk` completes to `x 2026-09-03 2026-09-03 Buy milk` and
reopens to `2026-09-03 Buy milk`, a line that has gained a date it never
had — and it broke the property #176's clickable checkbox leans on. Six
specs failed and two of them were that property. **The date has to go in
at creation, not at completion**, and the difference between the two is
the whole of why this ADR exists rather than a one-line change to
`#completed`.

## Where this is written down

**Not in `todotxt/CONFORMANCE.md`.** That document is the shard's, it
answers "what does the format require and what does this library do
about it", and none of the above is a fact about the format. Putting a
burl policy in it would make the shard look non-conforming in the
direction of a rule the format does not have — which is exactly the
misreading #287 already made once, in the other direction, off the
diagram.

The shard gained one thing: `TodoLine#with_creation_date`, a setter
beside `#with_due` and `#with_pair`. It picks no date and decides
nothing; it is what a caller reaches for when the caller knows
something.

## The markdown grammar is the second consumer (2026-09-02)

Written after this ADR was drafted, and it needs no new rule.

A markdown checkbox line is `- [ ] ` followed by a **complete, valid
todo.txt line**, `x` marker included when it is done. The checkbox
mirrors the marker rather than replacing it, so the text after the
sentinel materialises the whole task on its own and the box is a
rendering of what the line already says. That is the same principle
this ADR rests on -- nothing about a line is kept anywhere the line's
own text cannot produce -- and it is why the box is derived in one
direction, text to checkbox, with no arbitration between two sides.

**Adoption is the one place that runs the other way.** A markdown note
written before this grammar has ticked boxes and no `x` in any line.
Deriving the box from the text there would silently un-complete every
finished task in the file, so first contact writes the `x` *into* the
line instead: checkbox to text once, text to checkbox forever after.

That completed task has no date anywhere, and rule 3 above already says
where to get one -- the block's `UUID.v7` timestamp, which for a task
ticked and left alone is when it was ticked. Same inference, same
caveat, second use. The alternative was stamping the day burl happened
to open the file, which is a worse answer to the same question.

**Which lines adopt was ruled on 2026-09-02, and this ADR is the
answer.** The marker is the creation date, so a checkbox line carrying
one is a line burl wrote and every other checkbox line is prose with a
box on it. There is no per-note opt-in, no fifth `notes.format` value
and no adoption pass over a file on open: adoption happens per line, on
the same "only on a write" boundary rule 4 already draws, when the
editor's leave pass finds a line this session wrote. `Burl::MarkdownFlush`
is that rule and `Tasks::Task#adopted?` is the reading of it. Nothing
new is stored anywhere, which is what let the ruling be made without
touching the schema -- the fact was already in the line.

Its cost is real and was accepted rather than missed: a markdown note
you only ever *read* stays inert. No projects, no due dates, no
filtering, until each line is edited, so a half-edited note is
half-adopted. That is the same asymmetry the Consequences section
below already records about the creation date itself, and it is the
price of never reinterpreting somebody else's file.

## The amendment rule 3 needed (2026-09-02, #292)

Rule 3 above used to give two reasons for leaving the backfill in
`#toggle_todo!`. The first stands. **The second was wrong, and it was
wrong in the way that matters: it declared a question unanswerable.**

It said "was this row edited this session" *can only* be asked as a
comparison against `@body_base`, which moves forward on every autosave
flush -- so the answer would depend on whether the 1.5s debounce
happened to fire, a coin toss rather than a rule. Every word of that is
true about `@body_base`, and none of it is true about the question. The
buffer can keep a second snapshot, taken where it is loaded and
advanced by nothing else, and ask the same comparison against that: the
autosaver cannot reach it, so the answer is the same whatever the timer
did. `App#body_row_written?` is eleven lines and `@body_entry_text` is
one.

Two things follow, and only one of them is a change of behaviour.

**Rule 3's decision is unchanged.** A todotxt line that was already in
the note when the buffer loaded is still not backfilled on an edit, and
now for the reason that was always the real one: rule 4's boundary.
Open a todo.txt somebody else maintains, change one line, and stamping
every edited row would hand the other forty today's date. That is a
policy, it is the same policy the "only on a write" rule states, and it
does not need a coin toss to hold it up.

**Rule 2 was quietly sitting on the same flaw and is fixed.** A line
with no block id had never been stored -- except that a flush *assigns*
those ids, so a task typed at the top of a session and autosaved before
the user left came back with an id and was silently not stamped.
Whether ADR-0031's own rule 2 applied therefore depended on the 1.5s
debounce, which is exactly what its rule 3 refused to build on. It asks
`App#body_row_added?` now: no id, or an id the entry snapshot does not
know. Pinned by `todotxt-stamp-survives-a-midway-save`, which performs
the mid-session flush as `Ctrl+S` because a script cannot make the
autosaver's own tick reach `#flush_body!`.

The general lesson is worth more than either fix: *"this cannot be
known"* is a much stronger claim than *"the thing I reached for cannot
know it"*, and an ADR that writes down the first when it measured the
second forecloses the answer for everybody who reads it afterwards.

## What the reading view draws, in both grammars (2026-09-02, #309)

The Consequences section below says "the reading view does not draw the
creation date (#286 declined to label it), so this is visible in the
editing view and in the file, and nowhere else". That was written while
there was one producer of a task on screen. #292 made a second one, and
it was not obeying the sentence: an adopted markdown checkbox line drew
its `x`, its completion date and its creation date as prose, where
`app_todotxt.cr`'s view of the identical task drew none of the three.

**#309 is that sentence applied to the second producer, not a new
rule.** An adopted checkbox item draws its box and its words; the
marker and both dates are suppressed, exactly as they are for a todotxt
line. `Burl::MarkdownDisplay` is the projection and carries the
argument; `Markdown.without_run` is where it is applied, which is
cmark's snapshot rather than the source line, because rewriting the
line before the parse can change a paragraph into a heading or grow a
nested list out of a task whose text begins with `- `.

Three boundaries came with it, and they are the parts worth keeping:

- **Suppression is keyed on the marker and nothing else.** A line with
  no creation date behind its sentinel is prose with a box on it, and
  `- [x] x marks the spot` keeps every character it has. That is the
  same reading of the same fact `MarkdownFlush.adopted?` and
  `Tasks::Task#adopted?` already make, asked of the body line rather
  than of the drawn text -- which is why `Markdown::Node` gained a
  second narrow source position after `table_row_line`.
- **Nothing writes.** The `x` and both dates stay in the buffer, in the
  file, and in the editing view. Rule 4's boundary is what a rendering
  change must not cross, and `body_drawn` beside `body_text` in the
  render manifest is how a frame says so out loud.
- **The tags are deliberately not coloured**, which is the half of
  "draw it the way `#todotxt_lines` does" that was declined rather than
  deferred. Suppression makes an adopted item look like the unadopted
  one beside it; colouring `+project` would do the opposite, inside one
  list, with nothing on screen to explain which is which -- and a
  markdown note is mostly not tasks, so the same word would mean one
  thing in a list item and another in the paragraph above it.
  `#todotxt_lines` has neither problem, because every line of a todotxt
  note is a task and all of them are adopted.

## Two refusals the implementation found (2026-09-02)

Both about when `TaskDates.stamp` (`backend/src/burl/task_dates.cr`)
writes nothing at all, and both found in a spec rather than in the
design.

**Never date a task after its own completion.** A render scenario
pasted `x 2026-08-22 Email the list` into a note and got back
`x 2026-08-22 2026-08-23 Email the list` -- a task claiming to have
been created the day *after* it was finished. `stamp` refuses that now:
for a line that already carries a completion date, it will not write a
creation date later than it. The comparison is lexicographic on
`YYYY-MM-DD`, exact for well-formed dates and deliberately not made
safe against the malformed ones the reader accepts (`2026-13-45`
parses, because files contain it) -- those compare as strings too, and
the worst outcome is a refused stamp, which is the side to fail on.

The consequence is worth stating plainly, because it reads as a gap and
is not one: **a completed task from before this rule keeps no creation
date at all.** burl does not know when that task was made, and today is
provably not the answer -- a date that is merely present is worse than
one that is absent, the same argument the Consequences section below
already makes about an inferred date on an edited legacy line.

**Reopening stamps nothing.** The temptation is symmetry with rule 1 --
if completing adds a date, un-completing should touch one too -- and
symmetry is wrong here. A line burl completed already carries its
creation date, so `#reopened` clearing the marker and the completion
date gives back byte-identical the line that was there; that is the
round trip "What it buys" describes above. A *legacy* completed line --
ticked before this ADR, carrying no creation date -- is where stamping
on reopen would be actively wrong rather than merely redundant:
`x 2026-08-01 Buy milk` would untick to `2026-08-23 Buy milk`, a task
now claiming to have been created three weeks after it was finished --
the same nonsense the completion-ordering refusal above exists to
prevent, arrived at from the other direction. Rule 1 asks for a date on
a line burl completes; nothing asks for one on a line burl reopens.

## The second writer (2026-09-10, #490 and #495)

Written when `Burl::TaskWrite` gave the UI a way to complete a task in
a note it holds no buffer for (#442's tick on the aggregate), and the
lane building it reported a conformance gap in `burl-mcp`'s
`burl_task_complete` against **rule 3**. That report was wrong, in a
way the rule invites and this section exists to close.

**The wrong reading, kept visible.** `TaskWrite#complete` stamps a
completed line's creation date off the block's `UUID.v7` id when the
line has none, as `App#toggle_todo!` does; `#task_complete` in
`mcp/tools.cr` calls `#completed` and stamps nothing. Read as "the MCP
path skips rule 3's inference", that is a defect. It is not. Rule 3
scopes the inference to `#toggle_todo!` *by name* and argues why: the
gesture is discrete, names one line, and is itself the write that
destroys the uuid, so the read has to happen there or nowhere. A
tool call has no such gesture. **On rule 3 the MCP path is
conformant.**

**What is actually wrong is one layer up.** This ADR names the MCP
server nowhere. Its headline is *every task line burl writes*, rule 1
is *completion requires creation, in burl*, and the Context records
that the shard's `#completed` "emits no creation date a line did not
already have". So an assistant completing an undated line through
`burl_task_complete` leaves it with a completion date and no creation
date, which is exactly the shape rule 1 forbids -- and nothing in the
file says whether that writer was ever meant to be bound. It was
written against the UI's writers, and there is a second writer that was
never considered. Every rule above was stated as "burl", and burl has
two front doors.

**Amendment: the MCP tools are a writer, and these rules bind them.**

- **Rules 1, 2 and 4 bind the MCP path.** A write is a write.
  `burl_task_complete` must leave both dates on the line it completes;
  `burl_task_create` already stamps `now` (rule 2, and it was the one
  tool that did); `burl_note_set_body` stays exempt under rule 4's
  whole-body-replace boundary, which was always the right reading of
  it.
- **Rule 3 does not bind it, and that is stated rather than left to be
  inferred.** The inference needs a discrete gesture that is itself the
  write destroying the uuid, so it can be read at the last moment it
  means anything. `TaskWrite#complete` has one -- it is the aggregate's
  tick, the same gesture as `#toggle_todo!` addressed by a different
  route -- and reads the id off the base blocks it is about to merge
  against. A tool call completing a line by number has none; for a
  legacy line it stamps `today` under rule 2's fallback, the same
  answer `#toggle_todo!` gives when the id cannot say (`TODAY_OVERRIDE`
  or a non-v7 id), and the same "wrong but bounded" the rule already
  accepts. **Extending the inference to the MCP path is not a
  conformance fix and should not be filed as one.**

**Where the fix lands.** Not here, and not in #495: Paul folded it into
#502 (the refactor proper), where `#task_complete`'s todotxt arm
converges on `TaskWrite#rewrite` and inherits the stamp with the
recipe. Until then the gap is real and is recorded here rather than in
a ticket, on the freeze in force while #490's scope is set.

The general lesson, since this file already carries one: a finding is
two things, the defect and the citation, and the citation is the part
somebody acts on. The defect was real; the rule cited excluded the
writer by name, and the file's own text made that easy to miss because
it never said the writer existed.

## A marker carries the dates the parser requires (2026-09-13, #522)

Paul's ruling, on the day a markdown checkbox first became clickable:

> *"an x should be smart enough to insert the timestamps required for
> the parser so an x in the note should before save insert the right
> date and the same when its clicked be `x <date> <date>` and so on"*

Rule 1 above already says a line burl **completes** carries both dates.
This extends it to a line burl **finds** marked: wherever a done marker
arrives without the dates the completed form needs, burl supplies them
before the write rather than storing a line the format reads as
something else. Three consequences, and the first supersedes a rule.

### Adoption asks the parser before the write, not after

The section above says adoption runs checkbox-to-text on first contact.
It did that by parsing the line's todo.txt half and letting the parser
decide done-ness -- #284's rule, restated by #292: *the parser is the
only opinion, and there is no guard on the `x`*.

**That produced a ticked box on a line carrying no dates at all**, which
this section forbids. `x marks the spot` is a sentence whose first word
is a word; the parser reads it as a completed task with the word eaten,
`TaskDates.stamp` then refuses to date a task it believes is already
finished, and adoption wrote a box and nothing else.

The parser is still the only opinion. It is asked **before** the write
now: the creation date goes in front of the raw text first, which moves
the `x` out of the marker slot, and only then is done-ness applied --
from the **box**, which for a line burl has never written is the only
thing that carries it. `2026-09-02 x marks the spot` parses open, dated,
with its text intact; completing it gives
`x 2026-09-12 2026-09-02 x marks the spot`, which round-trips with every
character in place.

This is not the box becoming authoritative in general. The objection to
that stands and is about the *steady state* of a line that already has a
todo.txt half to disagree with; a prose line has none.

### A marker typed onto a dated line displaces its date, and that is repaired

Measured on a line burl wrote itself:

    - [ ] 2026-08-22 Call Mom      adopted, open, created 2026-08-22
      type "x "
    - [ ] x 2026-08-22 Call Mom    done, completion 2026-08-22, creation nil

todo.txt puts the completion date in the first slot after a marker, so
the person's creation date silently becomes a completion date. The task
then claims it was finished on the day it was made and never made at
all -- and `Tasks::Task#adopted?` asks for a creation date, so it starts
answering **false** and the line drops out of every todo.txt filter and
out of the aggregate. Rule 2's own inference cannot help: `.stamp`
correctly refuses to date a task after its own completion.

`TaskDates.restamp_marker` puts the date back in the creation slot and
completes on today. Its evidence is a contradiction rather than a
memory: the leave pass sets the box from the text on every adopted line,
so **burl never leaves a line whose box disagrees with its own text**,
and a line saying *not done* in its box and *done* in its text is one
somebody has typed into since the last flush. That invariant belongs to
a different method and is asserted rather than assumed.

An earlier form compared the line to the editing session's entry
snapshot, which was proof rather than inference. It was retired on a
measurement: the snapshot is keyed by block id, `BodyBlocks.flush!`
writes fresh ids back into the buffer on every autosave, and the
evidence therefore expired one debounce after the keystroke. A repair
that is right and usually absent is indistinguishable from no repair at
all.

**What it costs, and it is a reassignment rather than a loss.** Somebody
who types `x 2026-08-22 Call Mom` into an *open* box meaning "I finished
this on the 22nd" has that date moved to the creation slot and today
stamped as the completion. Both dates survive, the line is valid
todo.txt, and it is visible in the note -- against the alternative of a
task silently losing `adopted?` and every filter with it.

**Where it stops.** A corruption that has already reached the file has
been through a leave pass, so its box was set from its text, the
contradiction is gone and it is not repaired. Nor is a line that arrived
broken from another writer. The window closes on a flush rather than on
a clock, which is why it covers every corruption in the session that
types it.

### Rule 4's boundary holds, and the two writers differ about it

Rule 4 says burl rewrites a line only when it writes one. The repair
obeys it on the **leave pass**, which gates on "did this session write
this row" -- a note somebody else maintains can contain that same
contradiction because a person typed it, and repairing there would put a
date into a line burl has only ever read.

The **click** is deliberately ungated, and the asymmetry is the ruling
rather than an oversight. Paul ruled the same day that a click adopts,
which is already a rewrite of somebody's text; a click that also
repositions a displaced date is inside the authority the gesture was
given. The leave pass has no such authority over a row nobody touched.

### And the cost recorded above is now cheaper to pay

The section above accepts that *"a markdown note you only ever read
stays inert ... until each line is edited"*. Since #522 a **click on a
box** is one of those edits -- one press, no keyboard. That sentence
now describes a much larger set of moments than it did when it was
written, and the inertness it names is correspondingly easier to leave.

## Consequences

- Every task burl writes grows roughly eleven characters. The reading
  view does not draw the creation date (#286 declined to label it), so
  this is visible in the editing view and in the file, and nowhere else.
  That asymmetry is deliberate but is the thing most likely to want
  revisiting once a real file has a few hundred stamped tasks in it.
- An inferred date can be wrong for an edited legacy line, silently, and
  nothing marks it as inferred. Recording a provenance pair (`src:uuid`)
  was considered and rejected on ADR-0016's no-second-encoding rule: a
  fact stored twice is a fact that can disagree with itself.
- **Not configurable.** A setting is the right shape later, once there
  is a file's worth of stamped tasks to look at; choosing a default and
  a name now would be choosing them for a behaviour nobody has lived
  with. `settings.cr` is where it goes when it goes.
- **`TODAY_OVERRIDE` has to beat the uuid inference, not just the
  clock.** The render harness seeds a fresh `.burl` per scenario
  (`harness.sh`), so every block in it carries a `stable_id` minted
  seconds before the scenario runs -- rule 3's "inferred" date and
  `Time.local`'s "now" are the same day by construction. Without
  `TODAY_OVERRIDE` winning, a committed `.rules` asserting a backfilled
  date would pass today and expire at midnight. The cost is stated
  rather than hidden: under the override the harness cannot see the
  inference at all, so what proves rule 3 is
  `backend/spec/task_dates_spec.cr`, a spec of the pure function rather
  than of a rendered frame.

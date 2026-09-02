# 0031. burl retains a creation date on every task it writes

## Status

Accepted — 2026-09-02.

Extends the `todotxt` shard rather than changing it: the shard conforms
to the format and picks no dates, and this is burl's own rule on top.
Grew out of #287 (closed invalid) and #288's record of the spec
contradicting itself; implemented by #289. `CONFORMANCE.md` deliberately
says none of this — see "Where this is written down".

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

3. **Legacy items are inferred from the uuid, when they are edited.** A
   line that has a `stable_id` and no creation date takes the v7
   timestamp off that id. For a task typed and never edited that *is*
   its creation; for an edited one it is the last edit, which is wrong
   but bounded, and strictly better than stamping today on a task from
   three weeks ago. It must be read **before** the write that re-mints
   the id.

4. **Only on a write.** Create, complete, edit, toggle. Never on a line
   burl merely read, and never on a whole-body replace (paste, import,
   `burl_note_set_body`), where every line is "new" and none was
   authored now.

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

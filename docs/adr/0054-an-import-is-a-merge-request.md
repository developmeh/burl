# 0054. An import is a merge request: the incoming tree is held as a proposal, its clean changes apply on arrival, and trust decides who settles the rest

## Status

**Accepted — 2026-10-31**, by Paul, who answered all eight questions of
its review note (see References) by question prompt that day. Drafted by
lane-importspec for plan 280 against master `0bb3d6fe` before any code;
nothing here is built. Claims about the tree were read off that commit or
measured on it, and each says which.

His answers, which the sections below now state as decisions:

1. **The model is a held proposal** (option 2).
2. **A sender that is not trusted** has its clean items applied on
   arrival; only its contested items wait. He chose this over holding the
   whole proposal, knowing a stranger's file can then add or change notes
   before anyone has seen it.
3. **Accepting a note whose parent the proposal creates** accepts that
   parent with it, and the pane says so as the click lands.
4. **A proposal never expires.** It stays open until it is accepted,
   declined or superseded.
5. **serve's receive and `burl-backend merge`** follow the window's rules,
   and their reply says what applied and how many items wait.
6. **Each accept can be undone**, as one step.
7. **An agent may decide items** through an MCP tool. Each decision is
   recorded and shown as an agent's, and is undoable like any accept. The
   Work guidance rule that no MCP tool may drain is rewritten to say so
   when this is built, and holds until then.
8. **Policies his own machines can choose**: sender wins, primary machine
   and home wins, beside the guarded default. Most recent writer is not
   offered, so the rule that nothing depends on clocks agreeing stands.

On the import spec's review note the same day, he also ruled that **a
copy's deletion wins over a note the other side only moved or
reordered**. That replaces his earlier hold, which this record was
written to answer, so that shape is not contested here.

He approved the proposal pane's frames on 2026-10-31, on their review note
(see References), answering each question with the recommended option.
The pane opens in the main window, in place of the body and the context
column, with the tree and the footer still showing; it is not a second
window, which would mean a second burl process (ADR-0019). And no sender
can be set to hold everything until he looks, so clean items apply from
every sender.

On the held proposals review the same day he ruled two more. A shape
he has already ruled lands with his ruling from any sender, listed with
what applied on arrival and undoable, and never waits. And a drain from
before proposals that still has a question waiting becomes an open
proposal. On the senders review he ruled that a sender's trust and
policy travel in the file only (see *Policies per trust relationship*).

Ruled before this record, all by Paul on 2026-10-31, relayed by
burl-coordinator or answered in burl:

- **Trusted means his own machines, for now.**
- **The policy travels with the notebook.**
- **Identity stays loose until plan 411**: a hostname, or a token
  assigned at fork or export that he can name with an alias and reuse.
  It is not security, and plan 411's keys replace or sign it later.
- **Auto-resolution is configured per trust relationship**, with a
  guarded default, and his own machines may prefer an authority.
- **Each queued drain shows who sent it**, by identity once plan 411
  exists.

This record covers what happens between a copy arriving at home and its
changes landing there: which arrivals apply at once, which wait, how a
person or an agent accepts what waits, and what home keeps meanwhile. It
is for whoever builds the queue.

## Context and Problem Statement

Two copies of one notebook go out, A and B, and both change the first line
of the same note. Previewed first, B says *0 conflicts*. A comes home.
Previewed again, B says *1 conflict*. The preview was right both times. It
described a drain into the home that existed when it ran, and A moved that
home (measured, probe MR2). Today a preview is a snapshot, the drain
applies at once, and a person sees a second drain's real shape only after
the first has landed.

Today an import is an act. One write window adopts the copy's objects,
plans every change three ways against the base, applies them, rebuilds
the tree, advances the fork pin and the consumed record, and syncs links.
A conflict never blocks it: contested lines and fields keep home's value
and queue the other side for a person. Several shapes are not contested in
the queue's sense and are decided by a rule nobody sees: a deletion against
a move, a reorder on both sides, a rename against links home wrote since
(the import spec, I1, I3 and I4).

Paul asked for a different model, in these words, in the order he gave
them:

> I wanna treat these all as conflicts anything that can't be corrected by
> identity or timing. We also have that pending but I want to think of this
> like a merge request. If everything is no conflict it just passes but if
> the user wants to review they can. This also means the an agent can
> resolve the conflicts by seeing the conflcits at home and make the right
> decision. So there is some more input like rules based on trusted
> identies and home vs fork. I wanna be quite careful

> This needs more of a full pane diff view or even a 2nd window that gives
> more details previews and maybe even allows for imports per note to stay
> pending and even stack left unaccepted so work isn't blocked and home
> continues just holding the import. this also means it can refrain from
> dropping hahses for unresolved items

> so deep down I am thinking of something of a MR PR queue that can be
> accepted at each note level or in whole what we are tracking is fixed or
> locked pins of the tree and applying them when we want

> so this means I might have multiple queued drains

> and each queued drain should show who sent it when we have identity

> there is a very direct relationship to git here except we are heavily
> visual and promote auto resolution instead of explicit pull requests
> where approval is trust based instead of a gate

> trusted means my own machines for now and I think it means we can
> configure auto resolution of these decisions per trust relationship, a
> default that is more guarded and allowing me to prefer a authority when
> its just me on multiple machines and I ma just working not concurrently
> but distributed

> and the policy should travel with the notebook but lets not be too heavy
> about the whole machine identity it can be a hostname or something loose
> or a pinned hash we assign on fork or export and can reuse which is a
> standin for a known identity its not secure but if lets the user create
> an alias

### What already exists toward it

Most of the machinery a held import needs is in the tree, because a drain
already pins what it must keep:

- **A pinned tree outlives everything but its own removal.** `fork:`,
  `import:<id>:base`, `import:<id>:theirs` and `fork-written:` are named
  roots, and `Database#compact!` prunes only history snapshots,
  checkpoints and consumed records older than 365 days. It never drops a
  sync pin (read off source).
- **An unanswered conflict keeps its three objects** whatever else is
  pruned, because the conflict queue is itself a garbage-collection root
  (#361, read off source).
- **Planning later is planning.** `Import.plan` diffs the base against
  home's live tree at the moment it runs, so a tree held for a week is
  planned against the home of that week, with no extra machinery. MR1
  measured it: B, previewed after A landed, still applied cleanly beside
  A's edit.
- **A second drain of one copy builds on the first.** The base becomes
  the tree the first drain consumed (measured, MR4).
- **A drain is revertible.** The apply retains home's previous tree as a
  history root, and `Checkout.revert!` rewinds to it, unwinding the
  import's pins and queue (read off source).
- **What a held tree costs is what it changed.** Objects are
  content-addressed, so a held tree adds only the objects home lacks:
  about one per changed line and one per changed note. A copy that added
  20 notes of 20 lines brought home to 446 objects (measured, MR5).

Two things do not exist. Nothing records an incoming tree that has not
been applied: adoption and apply happen in one call. And nothing records
who sent a drain beyond the copy's lineage id (below).

## Decision Drivers

- Paul's rulings in Status, and his words above, which the decision
  quotes rather than paraphrases.
- **Everyone is offline** (Product guidance, 2026-10-11): a proposal is a
  record in the `.burl`, it takes effect whenever it is acted on, and
  nothing depends on wall clocks agreeing.
- **The preview is the drain**: the dry run and the apply share one
  planner, so what a person accepts is what lands (the design note at the
  top of `import.cr`).
- **A conflict never blocks** (ADR-0016 part 6). A held proposal must not
  block home's own work, which Paul also asked for directly.
- **A refusal is not a write**, and #432's validation runs before anything
  is adopted.
- **The MCP rule as it stands today**: *"Reintegration and conflict
  resolution stay read-only over the MCP -- no tool may resolve, import or
  drain"* (Work guidance). Paul's words ask to change it; this record does
  not change it, and the review asks.

## Considered Options

1. **The import stays an act**, and the contested shapes become new
   conflict kinds in today's queue.
2. **An import is a held proposal**: the incoming tree is pinned when it
   arrives, and applying it is a separate, later decision, per note or
   whole. Trust and a clean plan let it apply on arrival.
3. **Home keeps branches**: each copy is a line of history home holds in
   parallel, and a person merges a branch the way git merges one.

## Decision Outcome

Chosen: **option 2**, by Paul. It is the one that keeps what he ruled about a
drain, adds what he asked for, and is built from pins the tree already
has. Option 1 keeps the act and cannot hold a note pending. Option 3 holds
everything, but makes every reader of home ask which branch it means.

### The model, mapped to git

| git | burl | Where burl differs |
|---|---|---|
| a commit | a pinned tree (`proposal:<id>:theirs`, its base beside it) | content-addressed per note, not per file set |
| a branch, a pull request | a **proposal**: one incoming tree, its base, its sender, its state | one per arrival; the same lineage supersedes rather than stacks (below) |
| merge | **accept**, whole or per note | per note, not all or nothing |
| rebase | **re-plan**: the proposal planned again against home as it stands | automatic, every time it is shown or accepted |
| the signer | the **sender** | a loose alias until plan 411 |
| approval as a gate | **trust as a policy** | the default path is automatic; the queue is the exception |

Paul's framing is the spine: *"we are heavily visual and promote auto
resolution instead of explicit pull requests where approval is trust based
instead of a gate"*. The queue is where two things end up: contested items
no policy decides, and anything a person asked to look at. It is never a
stop every import makes.

### What a proposal is

When a drain arrives, by any route, home validates the source (#432),
adopts its objects and pins two trees under the proposal's name: the
incoming tree and its base. It writes one proposal record: the sender
(below), when it arrived, the lineage it claims, and a state (open,
accepted, declined or superseded) with a list of the items decided so
far. Then it plans the proposal against live home, exactly as a drain
plans today, and classifies the result:

- **Clean**: nothing contested and nothing queued.
- **Contested**: at least one item in the table below.

Clean items apply on arrival, whoever sent them: a clean proposal is
accepted whole, which is today's drain. A contested item stays open unless
the sender's policy decides it (below), and home goes on working. Paul
chose this for a sender that is not trusted too, over holding everything
such a sender proposes. So trust decides only who may settle a contested
item without a person.

A proposal never expires. It stays open until every item is accepted or
declined, or a newer drain from the same copy supersedes it.

### What queues: the contested shapes

*"Anything that can't be corrected by identity or timing"*: identity
settles a change when both sides name the same note by stable id and only
one side changed it. Timing would settle what remains only if two
machines' clocks could be trusted to order their edits, and the Product
guidance rules that out. What is left is contested:

| Shape | Why identity cannot settle it | Today | Ruled |
|---|---|---|---|
| A deletion against an edit | as above, with content at stake | the edit wins; since RESURRECTSUBTREE the whole folder comes back | "Whole folder comes back" is the default |
| Lines reordered differently on both sides | an order has no identity of its own | home's order stays, reported as declined (I3) | no |
| A note moved or reordered differently on both sides | one place per note | conflict row | today's queue |
| A field changed differently on both sides | one value per field | conflict row | today's queue |
| A line edited on both sides, overlapping | one text per line | conflict row | today's queue |
| A rename against links home wrote since | the link text names the old title | links break (I4) | "Rebind, like a local rename" (DRAINRENAMELINKS, on hold for this design) |
| An archive on one side against a move on the other | flag and place disagree | "the place wins" (CASCADEDRAIN) | ruled |
| An edit to a note archived at home | read-only at home | applied (Drain A) | queue it (#538, not built) |

A shape already ruled lands with its ruling, from any sender, and never
waits: it is listed with what applied on arrival, and undoable like any
of it (Paul, on the held proposals review).

A deletion against a move or reorder is not in the table. Today the note
stays and nothing says so (I1). Paul ruled the deletion wins, both ways
round: a move or reorder does not count as an edit, and only a change to
what a note says keeps it. That is how lines already behave. So the
deletion is a clean item, shown as a `deleted` row before it applies.

### Accepting, whole or per note

Accepting a proposal, or some of its notes, re-plans it against live home
and applies the chosen items in one write window, as a drain does today.
An item already accepted re-plans to nothing: home now holds what the
incoming tree holds, and the three-way plan finds both sides agreeing (read
off source, not yet measured). So a partially accepted proposal keeps its
original base, and nothing about the base has to move until the proposal
closes. Declined items are recorded in the proposal so that a re-plan does
not offer them again.

Accepting a note whose parent the proposal creates, and that is not
accepted yet, accepts the parent with it. Accept *Packing*, which the copy
made inside a new note *Trip*, and *Trip* arrives holding it; *Trip*'s
other notes stay pending. The pane says so as the click lands, so a
person who did not want *Trip* can decline it after.

Under decision 2 this rule has no case yet: a note the proposal creates
is a clean item, and so is a new parent, so both apply on arrival and
nothing new waits. It stays here for if a sender is ever held whole,
which Paul declined on the pane's review.

Each accept is one step that can be undone. Home takes a history snapshot
just before it, pruned as history is, and undoing the accept reverts home
to that snapshot and returns its items to pending. Undoing an older accept
also undoes everything done since, as reverting a drain does today.
*Superseded by [ADR-0071](0071-undo-takes-back-one-answer-not-the-notebook.md): undo takes back one answer, not the notebook (Paul, REVIEW 2339 Q1, 2026-12-07).*

A proposal closes when every item is accepted or declined. Then the
consumed record advances to its incoming tree, as a drain advances it
today, its two pins are dropped, and the next drain from that lineage
diffs from there.

### Several open proposals

A copy, a fork and a phone can each have one open. Each is re-planned
whenever it is shown or accepted, so accepting one changes what the
others show, and can add or remove their conflicts (MR2: 0 conflicts
before, 1 after). These are stated as mechanics rather than asked:

- **Order is the person's.** Proposals are listed by arrival. Accepting
  one in any order is allowed, because the re-plan makes order explicit.
  Automatic accepts happen in arrival order.
- **Overlap is shown.** A note two open proposals both change is marked in
  each, naming the other.
- **The same lineage supersedes.** A second drain from a copy whose
  proposal is still open replaces it. Its tree already contains the first
  one's changes, both have the same base, and items already decided carry
  over by note id. Stacking would plan the second against a base the first
  never left.

### Senders and trust before plan 411

**2026-12-08, Paul, REVIEW 2367 (plan 280, note 1067): only a person
trusts a sender, one sender at a time, and linking a machine grants a
sender nothing.** Plan 411 has landed, so "until plan 411, it means one of
Paul's own machines" below no longer settles it: a copy sent from a
linked machine starts not trusted, like any other. A policy other than
guarded needs the sender trusted first. A deciding policy answers every
contested item, including an edit to a note that is archived or in
Deleted (`archived_edit`, where Theirs leaves the note where it is, per
REVIEW 2332 Q3) and a file both sides changed (`attachment`). Its answer
names the policy in `decided_by` and can be undone like any other
(ADR-0071). The examples are in `backend/spec/senders_policy_spec.cr`.

What can say who sent a drain today, read off source:

- **The lineage**: `published_copies.copy_id`, minted when home publishes
  a copy or a fork. It proves the file descends from one home published,
  and nothing more: every `cp` of it carries the same id (#224).
- **The fork**: `fork_of`, the note a fork was made from.
- **The route**: the path a file was imported from, or the host serve
  received it from.
- **This machine's id**: `DeviceId`, a random id in this machine's config.
  It never travels in a `.burl`, so home cannot read the sender's.

So the interim sender is Paul's loose identity: a token home assigns when
it publishes a copy or a fork (the lineage id serves), which he can name
with an alias, such as "my laptop", and reuse across later copies from
that machine. It is **not security**: anyone holding the file holds the
token. Plan 411's keys sign it later or replace it. The sender is a slot
in the proposal record that plan 411 fills, not a field it redesigns.

*Trusted* is a property of an alias. Until plan 411, it means one of
Paul's own machines, as he ruled.

### Policies per trust relationship

A policy says, for each contested shape, what happens without a person.
It is set per alias and lives in the notebook, as ruled, so it travels
**in the file only** (Paul, on the senders review): a whole copy (a
published copy, Save As, `snapshot`) carries the senders, their trust,
their policies and which one is primary, and a drain never changes them,
from any sender. So no copy, trusted or not, can change who home trusts.
Which alias is primary is held beside its policy, so it travels the same
way.

There is one exception, which needs plan 411's trust records. A trust
record signed by a machine already cross-signed with home takes effect
when it arrives, a drain included. Paul ruled it on plan 411's identity
review (REVIEW 1097, item 3, 2026-11-01): *"Yes, if cross-signed"*. Trust
records wait for plan 411's later build. Its first build only makes a
machine cross-signed with home count as trusted (REVIEW 1102, question 1:
*"Just the link"*), so until the later build lands no such record exists
and the rule above holds without exception. The cost he accepted: a
stolen machine of his can grant trust through any drain until a sibling
machine revokes it.

- **Guarded**, the default: every contested item waits for a person.
- **Sender wins**: the incoming side wins each contested item.
- **Home wins**: home's side wins, and the item is recorded as declined.
- **Primary machine**: one alias's side wins whenever it is one of the
  two; otherwise guarded.

No policy orders edits by time, because the Product rule that nothing
depends on two machines' clocks agreeing stands.

**2026-12-08, correcting the table below (plan 280, note 1067;
burl-coordinator):** deletion against an edit is not a contested item.
The drain settles it, and edit beats deletion: an edited note comes back,
and a folder comes back whole. No row waits for it, so no policy decides
it, and its row in the table describes nothing that happens. Making a
sender's deletion win would be a new shape, and a new review.

What each does with each contested shape:

| Shape | Sender wins | Home wins | Primary machine |
|---|---|---|---|
| Deletion against an edit | the sender's side; a kept folder comes back whole | home's side | the primary's side |
| Lines reordered on both sides | the sender's order | home's order (today) | the primary's order |
| Note moved or reordered on both sides | the sender's place | home's place | the primary's place |
| Field or overlapping line | the sender's value | home's value (today's kept text) | the primary's value |
| Rename against home's links | rebind (ruled) | rebind (ruled) | rebind (ruled) |

A policy decides a contested item and nothing else. A clean item applies
for any sender.

### No window: serve's receive and `burl-backend merge`

A drain that arrives with nobody watching follows the window's rules. Its
clean items apply on arrival, from any sender, and so does each contested
item the sender's policy decides. Receive answers with the proposal's
state: accepted, or open, with what applied and the number of items
waiting. `burl-backend merge` prints the same, and `burl-backend
proposals` lists what is open.

### Agents

`burl_merge_report` lists open proposals, their items and their overlaps.
A new tool lets an agent accept or decide items. Each decision is recorded
as made by an agent, shown as such in the pane, and undoable like any
accept. That rewrites the MCP rule quoted in the drivers, and the Work
guidance changes with the build. Until then the rule holds.

## Consequences

- Good: a contested item never applies unless a policy allows it, and
  nothing waiting blocks home.
- Good: any accept, a person's or an agent's, is one undo away.
- Bad: a clean change from a sender nobody trusts lands before anyone has
  seen it. Paul chose this, for a collaborator's clean work to land at
  once.
- Good: a preview is never stale, because it is re-planned each time it is
  shown.
- Good: the pins, the conflict queue, retention and revert are reused, not
  replaced.
- Bad: a new table and new pins, so a notebook format change (v31 or
  later). An older burl refuses to write the file until it is upgraded.
- Bad: every open proposal holds its incoming tree's new objects until it
  closes. That is about one object per changed line (MR5), but a proposal
  nobody closes holds them for good.
- Bad: the main window gains a proposal pane that hides the body and the
  context column while it is open, so a note and a proposal cannot be read
  side by side. Paul asked for a "full pane diff view or even a 2nd
  window" and chose the pane: a second window means a second burl process
  holding the same notebook (ADR-0019).

### Confirmation

- MR1 to MR5 become specs: a re-plan after another accept, a stale
  preview, supersede, and the object cost.
- The playground's ops-random gains held proposals accepted in random
  order. Its claims hold after each accept, and an accepted item
  re-planned is empty.
- A spec per policy and shape, from the tables above.

## Pros and Cons of the Options

### 1. The import stays an act

- Good, because it is the smallest change: new conflict kinds in a queue
  that exists.
- Bad, because nothing can stay pending per note. A drain applies
  everything not contested, the moment it arrives.
- Bad, because a second drain is still previewed against a home the first
  is about to move.

### 2. An import is a held proposal

- Good, because it is what Paul described: pinned trees, accepted per note
  or whole, with trust deciding when.
- Good, because a trusted, clean drain behaves exactly as today's.
- Bad, because a format change and a new surface.

### 3. Home keeps branches

- Good, because it is the most general: any number of lines of work, and
  merges between any two.
- Bad, because home stops having one current state, and every reader (the
  window, the MCP, the export) has to ask which branch.
- Bad, because nothing Paul asked for needs it.

## More Information

- [ADR-0016](0016-sync-stable-ids-and-content-blocks.md) part 6: the
  three-way merge this keeps.
- [ADR-0026](0026-merkle-roots-are-named-roots-with-lifecycles.md): named
  roots, which proposals add a kind to.
- [ADR-0027](0027-the-resolver-becomes-an-editable-three-way-diff.md): the
  resolver a contested item opens.

## References

- **The import spec.** burl note 1023, *SPEC -- how an import combines two
  copies*; I1, I3 and I4 are its inconsistency labels.
- **The review for this record.** burl note under plan 280, *REVIEW
  2026-10-31 -- an import is a merge request*.
- **The pane's frames.** burl note under plan 280, *REVIEW 2026-10-31 --
  the proposal pane: frames*; four frames over the `import-preview-cancelled`
  golden.
- **The held proposals review.** burl note under plan 280's SLICE MR,
  *REVIEW 2026-10-31 -- held proposals: a shape you already ruled, and
  conflicts waiting at the upgrade*.
- **The senders review.** burl note under plan 280's SLICE MR, *REVIEW
  2026-10-31 -- does a sender's trust and policy come home with a drain?*
- **Probes MR1 to MR5.** Throwaway spec on master `0bb3d6fe`, never
  committed. MR1: disjoint edits, B planned before and after A. MR2: the
  same line, 0 conflicts before A and 1 after. MR3: A deleted and B
  edited, so the note survives in either order. MR4: a second drain of
  one copy diffs from the first's consumed root. MR5: 20 notes of 20
  lines, 446 objects.
- **The design note at the top of `import.cr`.** `backend/src/burl/import.cr`,
  module comment, "The dry run".
- **compact!'s pruning.** `backend/src/burl/database.cr`, `Database#compact!`;
  `CONSUMED_KEEP_DAYS` = 365.
- **The conflict queue as a root.** #361; `Merkle::REACHABLE_CTE`.
- **RESURRECTSUBTREE.** Plan 280; merged in `fbb29aae`.
- **DRAINRENAMELINKS.** Plan 280's backlog; on hold for this record.
- **CASCADEDRAIN.** Plan 280; lane-564.
- **Drain A.** #538; `backend/spec/archive_drain_spec.cr`, pending
  example.
- **Lineage ids and `cp`.** #224; `published_copies` in
  `backend/db/schema.sql`.
- **DeviceId.** `backend/src/burl/device_id.cr`.
- **Plan 411.** Identity and trust; keys, not yet built.
- **Plan 412.** Fork a note; `fork_of`.
- **The MCP rule.** Work guidance, note 177, *The MCP server and the
  notebook*.

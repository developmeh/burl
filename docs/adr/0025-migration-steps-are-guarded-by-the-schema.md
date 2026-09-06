# 0025. A migration step is guarded by the schema, not by the version number

## Status

Accepted — 2026-08-23 (ticket #162, generalising #160).

**Amended — 2026-09-06, because a decision this ADR did not name walked
straight into the hazard it exists to prevent.** Ticket #108 built a
write guard for `Burl::WriteTransaction.open`: refuse a write when the
open file's schema is one this build does not understand. Its first
version read `version > Migrate::CURRENT_VERSION` — not a migration
*step*, so nothing here technically forbade it — and shipped failing
three of `migrate_spec.cr`'s own examples, against files this ADR's own
context table already names as real (`~/Documents/untitled.burl`,
`~/repos/burl/burl.burl`, both stamped 7 by the shader branch months
before it merged). Once `Burl::Migrate.run`'s probes bring such a file
current, its schema is byte-for-byte what a fresh database has — and its
`user_version` stays elevated forever after (the stamp is forward-only),
permanently decoupled from what the schema is. A guard reading the
number cannot tell that file apart from one #108 built by hand, stamped
forward with nothing done to its schema: the number is identical either
way. The three failing specs were not wrong; they were this ADR's own
argument, applied to a caller the Decision below happened not to name.
**The rule below now reads "any decision about a file's schema", not
"a migration step"**, and `Burl::SchemaKnowledge` — the schema comparison
`WriteTransaction.open` now reads a cached verdict from — is that
decision, built the same way every step already was: by asking what is
there, never by reading `PRAGMA user_version`.

## Context

`Burl::Migrate.run` brings a `.burl` up to the current schema when
[0011](0011-sqlite-lean-tail-polyglot.md)'s file is opened. Since the
first step it has keyed on `PRAGMA user_version`:

    migrated = true if version < 2 && to_v2(conn)
    if version < 4 && to_v4(conn)
    if version < 6 && to_v6(conn)

That is a correct design under one condition: exactly one lineage
allocates from the counter. burl has not met that condition for months,
and the collision is on disk rather than in a branch.

| database | `user_version` | allocated by |
|---|---|---|
| `~/Documents/untitled.burl` (live personal notes) | 7 | the shader branch |
| `~/repos/burl/burl.burl` (live dev notes) | 7 | the shader branch |
| `burl-history/playground.burl` | 8 | `history-153` |
| `burl-history/playground-travel.burl` | 8 | `history-153` |

`master` was at 6 while all four of those files existed. Neither branch
was ever pushed; a `PRAGMA user_version` is written into the file, so a
branch that is never merged still spends a number permanently.

**The failure this produces is silent in both directions and only one
of them was ever guarded.** A step written `version < N && !probe`
short-circuits on the number. A file some other lineage stamped *above*
N arrives missing the thing the step adds, fails the version test, and
the step is skipped — nothing raises, nothing is logged, and the probe
that would have caught it sits behind the guard that skipped it. The
probe in that shape only *narrows*: it stops a step running on a file
whose schema already has the thing under a version that says otherwise,
which is what a `Burl::SqlExport` restore produces (current schema, no
header pragma). That is the rarer disagreement.

**That parenthesis is now historical (#55, 2026-09-06).** `SqlExport`
emits the source file's own `PRAGMA user_version` inside its
transaction, so a dump written from this commit onward restores stamped
rather than at 0. Two things follow and neither changes the decision
above. Every `.sql` file written *before* that commit is still exactly
the population described here — current schema, no header pragma — and
the ladder's existence guards are what keep those readable, so none of
them may be relaxed on the strength of a stamp. And the correct stamp
buys no shortcut in either direction, because since this ADR nothing in
`Migrate.run` branches on the number at all.

Two instances reached users' files:

  - #160's `extension` column would have been skipped on any file
    stamped 10 or above, which is what the next branch cut from `master`
    will produce. The spec for it failed with `table notes has no column
    named extension`.
  - `version < 3 && !table?(conn, "objects")` skipped the object store
    on a file with `user_version >= 3` and no `objects` table, and the
    end-of-run tree rebuild then skipped it too — because "no object
    store" reads as "no tree to be stale". Such a file opened clean with
    no Merkle tree at all.

Raising the number does not fix this. Taking 9 clears 7 and 8 by the
luck of being above them; it says nothing about the 10 a branch cut from
here will take, and two such branches already exist.

## Decision

**Every migration step is guarded by a probe for the thing that step
creates, and by nothing else.** No step reads `PRAGMA user_version`.

    if !column?(conn, "notes", "extension")     # not version < 9 && ...
    unless table?(conn, "blocks")
    unless objects_allow_block?(conn)
    if !live_tree_current?(conn)

**Amended 2026-09-06: the rule is not scoped to migration steps.** Any
decision this codebase makes about whether a file's schema is one it
understands — a step deciding whether to run, ticket #108's write guard
deciding whether to refuse, anything added later that asks the same
question — is a probe for what is actually there, never a read of
`PRAGMA user_version`. A caller that is not itself a step is not
exempt; the failure a version check produces is identical regardless of
which layer commits it. `Burl::SchemaKnowledge` is this rule applied to
"may this build write here": a normalised set of `(type, name)` pairs
and per-table column names, compared against what `schema.sql` declares,
asymmetrically — an object the file has and this build's schema does
not is refused; an object this build's schema has and the file does not
is silently `Burl::Migrate`'s job, exactly as it already was for every
step above.

Four rules follow, and they are the part that is easy to undo by
accident:

1. **The probe replaces the number; it does not join it.** `&&` with a
   version is the bug, not a cheap short-circuit in front of the fix.
   A structural precondition may sit to the left of an `&&` — `#to_v2`
   has one, because it writes `notes.body` and that column stopped being
   writable state at v5 — but a *number* may not.

2. **A step that creates several things needs a probe per thing.** One
   guard over all of them reads the first answer and skips the rest.
   `#to_v3` creates five schema objects and asks five questions;
   `#to_v5` asks three.

3. **A step must report whether it actually wrote.** With the numbers
   gone, "this step ran, so it wrote" is no longer true by construction,
   and `Database.open` turns the returned flag into
   `database.save if Migrate.run(...)` — so [0011](0011-sqlite-lean-tail-polyglot.md)'s
   lean ZIP tail is rebuilt exactly when something changed.
   Under-reporting loses the write; over-reporting costs a whole-file
   save.

4. **A step that invalidates the Merkle tree says so**, by deleting the
   `'live'` row from `merkle_roots`. This is new with the decision
   rather than incidental to it: once steps can run on files that
   already have a tree, a reseed of `blocks` or a recreated
   `note_hashes` leaves a tree that `#live_tree_current?` — which asks
   only what serialisation the live root is written in — reads as
   current. Dropping the root makes the same guard answer "no live
   root", which it already defines as *rebuild*.

**`CURRENT_VERSION` and the `PRAGMA user_version` stamp stay**, forward
only. The number becomes bookkeeping: it says roughly which schema last
wrote the file, which is the one thing an integer with three
uncoordinated allocators can still honestly do. A file another lineage
carried to 12 keeps 12.

Where a step has nothing structural to probe for, the probe reads the
data the step produces rather than falling back to a number:
`#live_tree_current?` reads the serialisation tag off the live tree, and
`#to_v2` computes the exact set of link bindings it is missing.

## Consequences

**Parallel branches stop being a schema hazard.** Three lineages may
allocate 7, 8 and 10 with no coordination; a file stamped by any of them
receives every step it is actually missing, from every branch, in any
merge order. Reconciling the numbers becomes a merge decision that costs
nothing rather than a correctness question — which is what #162 was for.

**Migration became repair.** A step now runs on any file lacking its
output, whatever produced that state: a lineage collision, a
`Burl::SqlExport` restore, a hand-edited database, a dropped table. Four
of `migrate_spec.cr`'s new examples are repairs of files no released
burl could have written, and they pass for the same reason the ordinary
path does.

**The cost is one schema lookup per step per open** — a
`pragma_table_info` or a `sqlite_schema` row, both indexed, on a
transaction that is already open. That is what buying order-independence
costs, and it is paid once per open rather than once per frame.

**Every new step must bring a probe, and reviewers have to check for
one.** There is no compiler error for a step that guards on nothing and
runs every time, nor for one that a future `version < N` quietly
narrows. `backend/spec/migrate_spec.cr` is where this is enforced: each
step has a fixture wound back to before it and stamped with a
`user_version` that says it is done — at 8, which `history-153` really
writes, and at 12, which only a probe survives — plus an example
asserting the fixture genuinely lacks the thing, without which the
others can pass against a file that never needed the step.

**Downgrading is still not supported.** An older burl opening a file
stamped 9 runs none of its steps, because every one of *its* steps is
still guarded on a number. This decision protects files moving forward
through any lineage, not backwards.

**Reading a file genuinely ahead is still fine; writing to one is not,
and that gap is now closed rather than merely observed** (ticket #108,
amended 2026-09-06). "Downgrading is not supported" was always true of
migration and never made into a rule about writing — nothing stopped an
old binary's ordinary write path from landing on a schema it did not
understand, silently, which is what #108 measured. `Burl::
SchemaKnowledge` is the same probe-not-number rule this ADR already
states, aimed at that question specifically: a file's *schema*, not its
stamp, decides whether this build may write to it.

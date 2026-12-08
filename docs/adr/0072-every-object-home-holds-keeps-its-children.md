# 0072. Every object home holds keeps its children

## Status

**Proposed 2026-12-08, burl-history**, at burl-coordinator's ask, from SLICE SQUASHCLOSE (plan 280, note 2405; filed by burl-trust out of SENDINGEST, plan 411). Not built, and not scheduled. It changes what an older burl may do to a newer file, so it is for review before anyone builds it.

## Context and Problem Statement

A drain walks the copy's tree to find the objects home lacks. SENDINGEST (plan 411, on burl-trust's lanes and not yet on master) skips that walk when the copy's root is one of home's roots. A drain with any real change still walks the copy's whole tree twice: once to scope it (about 8 s on a 331 MB copy) and once more under the write lock (about 7 s). The walk could stop at the first object home already holds, if holding an object meant holding everything under it. Today it does not.

What is true today, read on master `d8e73f1de`:

- Everything **reachable** from home's roots (`Merkle::REACHABLE_CTE`) is held with every object under it, because every path that deletes objects deletes only unreachable ones, through the `object_delete_allowed` gate. SENDINGEST's `reachable_closed_spec` checks this after `gc!`, `squash_note!`, `compact!`, `Checkout.revert!`, `EdgeLists.flatten!`, `prune_undo!` and `strip_copy!`.
- An object nothing reaches need not have its children. `object_edges.child_hash` has no foreign key; only `parent_hash` cascades. `Merkle#squash_note!` deletes the unreachable versions of one note and leaves other unreachable objects that name them, so an older version of a parent note can survive with an edge to a deleted version of its child. SENDINGEST's spec "does not hold for an object nothing reaches" builds exactly that.

So a walk that stops at any held object can stop at one of those, and miss the objects under it.

## Decision Drivers

- A drain pays for the change it carries, not for the size of the copy.
- No drain ever adopts a tree with a missing child. Today #432's validation refuses one; that is a last line, not the rule.
- An older burl can never put a file back into the state the faster walk is unsafe on.
- Garbage is garbage: deleting unreachable objects early changes nothing anyone can read.

## Considered Options

- **A. Close on delete, and migrate once (SQUASHCLOSE).** `squash_note!` also deletes the unreachable objects that name what it deleted, transitively upward. A one-way migration removes the dangling garbage already in existing files: each unreachable object with an edge to an object the file lacks, and everything unreachable above it. Then every held object is closed, and the walk, and `.adopt_file!`'s second walk under the lock, stop at any held object.
- **B. Stop only at reachable objects.** Compute home's reachable set once per drain (one `REACHABLE_CTE` query, as `compact!` already runs) and stop the walk at any object in it. No format change and no migration, because the reachable set is closed today. The cost is that query on every drain, which is **not measured**.
- **C. Collect all garbage at squash time.** `squash_note!` runs `gc!` instead of its narrow delete. Closed by construction, but it costs a whole-store pass on every archive squash, which is what the narrow delete avoids, and it still needs option A's migration for existing files.
- **D. A foreign key on `child_hash`.** Rejected: a cascade on a child's delete removes the parent's edge and leaves a parent object whose hash no longer matches its edges, a corrupt object rather than a missing one.

## Decision Outcome

Proposed: **measure B first, then choose between A and B.** B gives the same walk with no format change, and is the better answer if one reachability query per drain costs well under the 7 to 8 s walk it saves. If it does not, A.

If A is chosen:

1. `squash_note!` deletes upward, inside the same `deleting_objects` window, so the invariant holds after every squash.
2. The migration takes the next notebook format number (v44 is held by #418-b, plan 280, pending REVIEW 2402). It is one-way and garbage-only: it deletes nothing any root reaches, and a spec proves the root and every `note_hashes` row are unchanged across it.
3. Older builds open a migrated file read-only (ADR-0025). That is what keeps an older `squash_note!` from creating dangling garbage again in a file whose newer drain relies on there being none. The write log (ADR-0070) lets an older build append note writes, which never delete objects, so it does not break the invariant.
4. The invariant is checked as a property, not only per path. `reachable_closed_spec` gains its stronger twin: after every deleting path, every **held** object has its children.

### Consequences

- Good: a send or drain with a small change pays for the change, plus the twice-named check (about 3 s at 331 MB, per SENDINGEST's measurement).
- Good, under A: "held means closed" is one rule for any later reader that wants to stop a walk early.
- Bad, under A: one more one-way format step, which pushes every older burl to read-only on a migrated file.
- Bad, under B: a whole-store query on every drain, cheap or not, and a rule ("stop at reachable") that every walker must remember instead of a property of the file.

## More Information

- SLICE SQUASHCLOSE, plan 280: note 2405. Its "Done when" list is the acceptance for option A.
- SENDINGEST, plan 411: the fast path, `reachable_closed_spec`, and the walk timings quoted here (burl-trust's measurement; not re-measured for this record).
- ADR-0025 (a newer file opens read-only), ADR-0063 (delta edge lists; `EdgeLists.flatten!` runs before a squash), ADR-0070 (the write log an older build may append to).
- Not established here: whether any path other than `squash_note!` leaves a held object open. SENDINGEST's spec covers reachable objects only; option A's step 4 is what would show it.

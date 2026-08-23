# 0026. `merkle_roots` rows are named roots with lifecycles

## Status

Proposed — 2026-08-22. Written before either #153 (history retention)
or #149 (reintegration) lands code, because both are queued to write
rows into the same table and the same schema bump, and the expensive
mistake here is two features assigning that table different meanings in
one migration nobody can undo.

## Context

[0016](0016-sync-stable-ids-and-content-blocks.md)'s addendum gave a
`.burl` a content-addressed object store: `objects` is append-only,
`merkle_roots` is the GC root set, `'live'` names the current tree, and
`REACHABLE_CTE` walks from **every** row — an object nothing names is
garbage by definition, and `Merkle#gc!` (called from
`Database#compact!`, [0014](0014-reclaiming-space-with-a-measured-vacuum.md))
frees it.

Two features now want to write additional names into that table, and
they arrived independently:

- **Reintegration (#149**, ADR-0016 §6) records *fork points*: `pin!`
  marks where a published copy diverged, so
  `Diff.between_roots(store, pin, store, live)` can answer "what has
  each side done since" with one store. A fork point is *retired* when
  the apply that used it advances it; its task list already flags that
  "an unretired pin is a leak `garbage_bytes` cannot report".
- **History retention (#153)** wants *snapshots*: a name written before
  a destructive operation, so the objects behind a deleted note — or
  behind the whole pre-import tree — stay reachable across a
  `compact!`, and recovery stays possible whenever the recovery surface
  gets built. A snapshot is *pruned* by policy, deliberately much
  later.

Same table, same GC semantics, opposite lifecycles. And the two meet in
one place that forced the question now rather than later: **reverting a
reintegration.** A merge of synced content is a destructive write like
any other; the state that makes it reversible is a retained root of the
home tree captured immediately before the apply — a *history* row whose
creator is an *import event*.

Two shapes were considered:

- **Two tables** — `merkle_roots` for sync pins, a new `history_roots`
  for snapshots. Rejected: `REACHABLE_CTE`, `garbage_bytes`, `gc!` and
  every consistency check would grow a `UNION` over two tables that
  mean the same thing to all of them, and the one query that *does*
  distinguish (pruning) is a `WHERE` either way.
- **One table, kinds encoded in a name convention** (`history/...`,
  `pin/...`). Rejected: lifecycle queries become string parsing, and a
  convention is exactly the kind of agreement this ADR exists because
  two features cannot be trusted to keep implicitly.

## Decision

**A `merkle_roots` row is one concept — a name that pins a whole tree
against collection — and rows differ only in lifecycle.** Schema v8
makes the lifecycle explicit with a `kind` column:

    ALTER TABLE merkle_roots ADD COLUMN kind TEXT NOT NULL DEFAULT 'pin'
      CHECK (kind IN ('live', 'pin', 'history'));

- **`live`** — the current tree. Maintained by `Merkle` on every write,
  replaced in place, never retired. Exactly one row: a partial unique
  index (`WHERE kind = 'live'`) says so in the schema rather than in
  prose.
- **`pin`** — a sync fork point. Created by `publish_copy_to`, advanced
  and retired by the apply transaction that consumes it (#149). A
  `kind = 'pin'` row with no live import is now a *checkable* leak.
- **`history`** — a retention snapshot. Created before every
  destructive operation, pruned by policy inside `compact!`, before
  `gc!` runs.

GC does not change at all: `REACHABLE_CTE` keeps walking every row
regardless of kind, which is the entire point of keeping one table.

### Capture: per destructive operation

A `history` root is named before **note/subtree delete, import apply,
and revert** — the operations that destroy state — not on every save.
The objects are already written on every `touch!`; capture is only the
naming row, so per-save retention (full version history) remains a
policy extension of the same mechanism, deliberately not taken now.

Names are opaque and unique; `created_at` (already on the table, and
already outside the hash — see `serialize_note`'s exclusion of wall
clocks) is the human-readable half. No timestamps in names, no counter
semantics to defend.

**The invariant: every destructive operation — including a revert —
names a history root first.** Revert never destroys the state it
replaced.

### Revert: whole-tree checkout from a retained root

In scope for #153, backend-only: rebuild `notes` and `blocks` from the
store by walking a retained root — the reverse of `Merkle#rebuild!`'s
direction. The store carries everything needed (`stable_id`,
`parent_stable_id`, `sort_key`, `title`, `format`, `icon`, `rich_spans`,
block text); checkout preserves stable ids the way `Notes#restore`
does, because stable ids are what block-level merge and the link graph
key on. Derived state (`notes_fts`, `links`, `note_hashes`) is rebuilt,
not restored. Reverting an import additionally unwinds that import's
conflict-queue rows, found by import id.

Undelete — partial checkout, the verb, the surface — stays out of
scope, as #153 filed.

### Pruning, and what `garbage_bytes` means

Retained roots make their objects *reachable*, so `garbage_bytes` never
counted them and its meaning does not change; what changes is only the
expectation that a file's live size tracks its visible notes.
`compact!` gains one step: drop `kind = 'history'` rows past policy
(age- and count-bounded), then run `gc!` exactly as today.
`needs_compaction?` is untouched.

### The import records, settled here because v8 holds them

The provenance #149 needs lives in two v8 tables, so that the fork
pin, the pre-import history root, and every conflict row all hang off
one identity. Three things ADR-0016 §6 left open are settled by their
shape:

- **`published_copies`** — one row per publish, created by
  `publish_copy_to` and written into *both* files (the copy's row
  marked as the copy, which is also what *proves* a file is a published
  copy rather than a live database — nothing else in a `.burl` says).
  Carries the copy id (the **lineage**) and the root it forked from
  (the **version**). Two copies published from one byte-identical state
  are two rows, which is why the root hash alone could never carry
  identity.
- **`imports`** — one row per drain event (the **import event**),
  referencing its copy, the fork root it diffed against, the theirs
  root, the pre-import history root, and the merged root it produced.
  One import id names everything an import did — which is exactly the
  handle revert needs. The copy reference is **nullable, with a source
  kind**, because a published copy is only one way a theirs-side
  arrives (see the git scenario below).
- **`merge_conflicts`** — the queue, keyed on **(import, block)** and
  never unique on block alone; two imports touching one block are two
  entries. Sides are stored as **object hashes**, not text: the store
  is content-addressed, the import's pins keep all three sides
  reachable, and text copies would just be a second, unhashed truth.
  Per-block resolution is **in import order** — the resolver surfaces
  the oldest first, which keeps every queued *mine* describing text
  that is actually there, and costs a `seq` column instead of a
  re-basing pass.
- A consumed copy is **pinned to the version it was consumed at, not
  spent**: draining the same copy again finds nothing to do (the pin
  advanced), and a copy that kept living afterwards can be drained
  again from the advanced pin. "Cannot import anything different
  again" means a file whose claimed lineage does not chain from its
  consumed root is refused. Whether a *reverted* import un-consumes
  its source is answered by the same rule: the home side's record is
  authoritative, and revert rewinds it.

Historical hash columns on these tables (`fork_root`, `merged_root`, …)
are provenance, **not** GC roots: they deliberately carry no foreign
key into `objects`, because a retired pin's tree must stay collectable.
Only `merkle_roots` pins.

**Preconditions, checked before an import writes anything.** Three
gates, each refusing loudly rather than guessing:

1. **A common root.** The merge base must be a root hash both sides
   can actually produce a tree for: the fork pin (copy imports), the
   `%O` file (git imports) — and the home store must hold that tree,
   or be handed it by the source. A file that cannot name a common
   root never forked from this one and is refused; "find a base by
   similarity" is exactly the heuristic ADR-0016 rejects. Retention
   makes this gate cheap to pass: history roots keep recent ancestors
   present in both stores.
2. **Schema versions must meet, and older is not fatal.** A source at
   a *lower* `user_version` is migrated forward before the diff — on a
   scratch copy, because ADR-0017 makes the source read-only — using
   the same `Burl::Migrate` path every opened file takes. Only a
   source *newer* than the reading binary is refused: there is no
   downgrade path, by design, and pretending to read a future schema
   is how silent corruption starts.
3. **The source is at rest and provably a published copy** (its
   `published_copies` row marked `is_copy`) for copy imports; git
   imports substitute git's own guarantee that a blob does not move.

### A second front-end the engine must not preclude: git

A `.burl` kept *in a git repository* meets merge conflicts git cannot
resolve — but a custom merge driver (`.gitattributes` `*.burl
merge=burl`) hands a driver exactly `%O`/`%A`/`%B`: base, ours,
theirs, as files at rest. That is the same three-way merge #149
builds, arriving by a different transport, and it constrains the
engine's shape in two ways honored from the start:

- **The base is a parameter, not an assumption.** The engine takes an
  explicit base root and a theirs store; the sync pin is one way of
  *discovering* the base, git's `%O` file is another.
  `Diff.between_roots` already takes two stores, so this is API
  discipline rather than new machinery. (Retention helps here too:
  objects being append-only until pruned means the ancestor's tree is
  often still present in both sides' stores, and `%O` then only has to
  say *which* root is the base.)
- **`imports.copy_id` is nullable and rows carry a source kind**
  (`'copy'`, `'git'`, transports later): a git-mediated theirs never
  went through `publish_copy_to`, so no `published_copies` row exists
  and none of the consumed-copy rules apply to it.

The queue-not-block rule pays off doubly here: the driver can exit
clean with conflicts queued *inside* the merged file, so git records a
successful merge and burl owns resolution — no conflict markers in a
SQLite file. The driver itself is future work and not scoped by this
ADR; what this ADR guarantees is that building it is a front-end, not
a redesign.

### Version numbering: v8, with v7 left reserved

Master stamps `user_version = 6`. The unmerged shader lineage
(ADR-0023/0024, `adr-0023-shaders-local`) already stamps **7**. This
migration therefore claims **8** and leaves 7 to the shader work, so
the eventual merge composes instead of colliding.

The flagged hazard: a file brought 6 → 8 by this branch never ran the
shader v7 step, and a version-gated step skips it forever. At merge
time the shader step's gate must become presence-based (`migrate.cr`
already uses exactly that guard pattern for steps that add tables, for
exactly this class of reason).

## Consequences

- History and sync stop competing for one table's meaning: a row's
  lifecycle is data, pruning is `WHERE kind = 'history'`, leak
  detection is `WHERE kind = 'pin'`, and GC never learns any of it.
- Anything deleted or merged *after* v8 lands is recoverable whenever
  a recovery surface arrives; anything before it is gone. That
  asymmetry is why #153's retention half lands first and small.
- Reverting a bad reintegration becomes a backend verb with a spec,
  not a restore-from-backup story.
- `.burl` files grow until pruning fires: retained roots hold real
  bytes, and `garbage_bytes` truthfully reports them as *not*
  reclaimable. The policy bounds in `compact!` are what keep this
  finite, and they are the number to tune if a file surprises someone.
- The v8 migration ships #149's tables before #149's code. That is the
  cost of designing the bump once; a column #149 turns out to miss is
  a cheap additive step later, where a redefinition of row meaning
  would not have been.
- Two lineages now deliberately share a version-number fence (7/8),
  and the shader merge inherits one required edit (the presence
  guard). Recorded here, in the merge-planning note, and in the
  migration step's comment.

## Amendment, 2026-08-23: who retires a fork pin

This ADR left one question open — the one #149 records as *"who removes
a pin once a reintegration is finished, since a pin nobody retires is a
slow leak `garbage_bytes` will never report as garbage"*. Nothing did.
The answer is **a person, through a verb**, and not a policy.

`#publish_copy_to` mints `fork:<copy_id>`, and every drain **advances**
it to theirs' consumed root — deliberately, because that is what lets a
copy be drained again next week. No path retired one. So a fork pin was
a root that lived forever, and a root keeps a whole tree reachable:
publish ten copies over a year and the database carries ten pinned trees
it can never free, with `garbage_bytes` reporting none of them, because
reachable is the definition of not-garbage.

`Database#forget_copy!(copy_id)` drops the pin and the
`published_copies` row; `#published_copies` is the list to choose from;
`burl-backend copies` and `burl-backend forget` are the surface. The
objects are not deleted, only unrooted — they become ordinary garbage
that `#compact!` frees, which is the entire point, since the leak was
that they could never *become* garbage.

**Retention was the obvious alternative and is rejected.** `'history'`
roots already prune by count and age in `#compact!`, and reusing that
machinery for `'pin'` would have been cheap. It loses on the only
question that matters: an age policy silently destroys the ability to
drain a copy that still exists. The USB stick in a drawer is what
reintegration is *for*, and "burl refuses my file" three months later,
because of a background sweep nobody watched, is exactly the failure
#149 rejected when it chose to let a consumed copy keep living rather
than refusing it on sight. A copy stops mattering when the person says
so, because only they know whether the stick is still in the drawer.

The cost, stated plainly: forgetting is irreversible, and a later drain
of a forgotten copy is refused — the same refusal a stranger's file
gets, which is honest, because after this it is one. The amendment below
narrows *when* that refusal arrives.

## Amendment, 2026-08-23: a named root is also how a base is found

This ADR gave a `merkle_roots` row two jobs — keep a tree from being
collected, and say which lifecycle retires it. #195 gives it a third,
and it is a consequence rather than a new mechanism: **a tree named on
both sides of a fork is the two files' agreed base.**

The ticket that forced it is a plain one. `Import` gated on the source
carrying a `copy_id` this database issued, which made *how the bytes
were copied* the precondition — and a `.burl` records nothing about
that. `cp`, a file manager, a sync folder: all refused, all carrying the
same trees as the copy burl wrote. The stamp is the strongest evidence
there is and it stays the fast path; with no `copy_id` that resolves
here, `Import.discover_base` intersects `merkle_roots.hash` against
`theirs.merkle_roots.hash` and takes the newest tree both files name.

**Named, not merely present.** The tempting weaker test is whether
theirs' store *holds* the object, which would cover far more cases —
and it is wrong, measurably. `objects` never forgets: every `touch!` on
the way to a save stores the intermediate root it computed, so a store
holds a root for every state it passed through, not just the states it
stood at. Measured on a four-note fixture (seed Alpha, Beta, Parent,
Child; `cp`; delete Child on the copy), the copy's *live* root was
already in home's `objects`, because deleting Child lands on exactly the
tree home held before Child was created. Presence would have picked that
as the base, concluded there was nothing to do, and dropped the delete
in silence. A row in `merkle_roots` is the stronger claim — a tree a
side deliberately named — and two files naming the same non-trivial tree
is shared history, because a note's hash covers its stable id and those
are UUIDs.

**The one tree they can share by coincidence** is the empty forest.
Every `.burl` passes through it, its hash is identical in all of them
(`eaf2756442d3e863…`, measured), and a copy-out pins it — so two
unrelated databases each copied while empty name it for good. Discovery
skips it and refuses in those terms, because unioning two strangers'
files without a word is exactly what the old gate was right to prevent.

**Ordering is a quality choice, not a correctness one**, and the
distinction is worth keeping: every candidate is a tree both files
genuinely held, so any of them is a legitimate three-way base — an older
one costs a bigger diff and more conflicts, never a wrong merge. Newest
first by *home's* `created_at`, which is what `Merkle#roots` already
orders by. Home's, because the two files only agree on `created_at` for
rows that existed when the bytes were copied; a retention snapshot each
side takes of the same tree afterwards is a different row, with a random
name and its own clock. Within home it is monotone — `retain!` names the
live tree just before the write that would orphan it, `pin!` names it at
copy-out, `publish_root!` restamps `live` on every save. The known way
to order badly is a conflicted import's `import:<id>:base` pin, whose
`created_at` is the import's clock over an older tree.

**Two consequences worth stating rather than discovering.**

*Re-drains key on the tree.* `published_copies.consumed_root` keys on a
`copy_id` and a discovered source has none, so the apply pins theirs'
drained root under `import:<id>:theirs` — which makes it a root both
files name, so the next drain over the same bytes discovers it and stops
at *nothing to do*. `Checkout.unwind_imports` already retires that name,
which is why it is that name: a reverted discovered import has to become
re-drainable exactly as a stamped one does.

*`forget` promises less.* Reach is a property of the two stores' roots
now, so dropping the stamp and the pin cannot un-share a tree something
else still names — most obviously home's own live root, while home has
not written since the copy went out. That residue is a fast-forward of
the copy's work onto an unchanged home; the accident the verb warns
about is a stale copy landing on a database that has moved on, and
moving on is precisely what takes the last name off the fork tree.

**What discovery does not reach**, stated because it is the honest shape
of the feature: both files must still *name* the tree they parted at.
Retention fires on destructive writes (#153), so a divergence of pure
edits and creates names nothing new, and if neither file happens to
still name an older shared tree the drain refuses — measured: one root
each, none shared, while both stores still hold the fork object. What
makes this bearable in practice is the pin from #195's first half: a
database that has ever produced a copy carries a named tree for good,
and every `cp` of it inherits that name, so both files share one however
their divergence went. Closing the gap properly means naming a root
somewhere burl currently does not, which is a retention-policy decision
this ADR owns and #195 did not take — the numbers that ruled out keeping
every root are in that half (`burl.burl`, 7.42 MB over 121 KB of text,
4.89 MB reclaimable).

## More information

- Tickets: [#153](https://todo.sr.ht/~ninjapanzer/burl/153) (retention,
  revert), [#149](https://todo.sr.ht/~ninjapanzer/burl/149)
  (reintegration), [#60](https://todo.sr.ht/~ninjapanzer/burl/60)
  (attachments, still excluded from the hash and from all of this).
- ADR-0016 §6 and its addendum are the substrate; ADR-0014 owns
  `compact!`; ADR-0017 owns `publish_copy_to` and is why reintegration
  reads only published copies.
- The working plan and task lists live in the repo's `burl.burl` under
  *History and undelete (#153)* and *Reintegration (#149)*.

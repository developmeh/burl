# 0026. `merkle_roots` rows are named roots with lifecycles

## Status

Accepted — 2026-08-23. Written before #153 and #149 landed code;
both have since shipped against this schema, and the two amendments
below (fork-pin retirement, base-discovery-by-named-root) are the
decision holding under two rounds of real use rather than a proposal
still waiting on one.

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
  (*The middle clause was wrong about `mine_hash` and is corrected by
  the 2026-09-06 amendment below — the queue is a root of its own.*)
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
   *"Its row", singular, is corrected by the last amendment below: a
   file can hold several such rows and every one of them can be true,
   and which of them home may act on is a question about home's rows,
   not theirs.* *And a file holding a true row need not be the
   copy home published — see the final amendment: which trees it names,
   not which rows it carries, is what home can check.*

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
narrows *when* that refusal arrives; the checkpoint amendment further
below narrows it again, more than this paragraph alone would suggest —
once every save unconditionally names a checkpoint, a forgotten copy
that shares no destructive-write or copy-out history with home can
still find the pre-fork state through the checkpoint tier and drain
successfully, not just refuse honestly. `forget` still means "stop
tracking this copy as consumed"; it has never meant "make the two files
strangers," and after the checkpoint amendment that gap is wider than
"home's own live root happens to be unchanged."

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

**Ordering was called a quality choice, not a correctness one, and that
was wrong — see the 2026-09-07 amendment below (ticket #430).** The
claim was that every candidate is a tree both files genuinely held, so
any of them is a legitimate three-way base: an older one costs a bigger
diff and more conflicts, "never a wrong merge". The paragraph then
named its own counterexample and dismissed it — a conflicted import's
`import:<id>:base` pin, whose `created_at` is the import's clock over
an older tree. Ordering is now `Merkle#named_trees`, still newest first
by *home's* clock; home's, because the two files only agree on
`created_at` for rows that existed when the bytes were copied, and a
retention snapshot each side takes of the same tree afterwards is a
different row with a random name and its own clock.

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

## Amendment, 2026-08-23: a fourth kind, for a base nobody stamped or destroyed anything to get

The previous amendment named the gap and declined to close it: discovery
needs *both* files to still name the tree they parted at, and today only
two things cause a name to be written — a copy-out (`pin!`) and a
destructive write (`retain!`, `'history'`). A `cp`, a file-manager copy,
or a sync-folder drop that then only *edits and creates* on both sides —
never deletes, never copies out again — names nothing new on either
side, and discovery correctly reports no shared root even though both
stores still hold the fork object as garbage. This is the retention-
policy decision flagged as owed. Proposed here, not yet decided.

**Revised, 2026-08-23: a flat count/age window is the wrong shape.** The
first draft of this proposal kept the newest 20 checkpoints or 48 hours,
whichever came first. That is a proposal for divergence measured in
hours, and it was written before the actual requirement was stated: a
copy is expected to sit unmerged for **months**. A flat window does not
scale to that by widening it — 20 checkpoints covers a day of normal
editing; covering months at the same density means keeping thousands of
rows, which is the "keep every root" alternative already measured and
rejected. What follows replaces the flat window with a tiered one, sized
so that months of divergence cost about what a day did under the first
draft.

**Decision: a fourth `merkle_roots.kind`, `'checkpoint'`,
named unconditionally on every save that changes the live root, thinned
over time into three tiers instead of expired outright — independent of
`'history'`'s lifecycle.**

**The mechanism that makes months affordable: thinning converges rather
than deletes.** A checkpoint is not kept-or-dropped on one clock. It
passes through three tiers as it ages, and at each transition every
checkpoint in a closed time bucket (a calendar day, a calendar month) is
collapsed down to *one* survivor — the newest in that bucket — rather
than dropped outright:

- **Dense** — every checkpoint, unthinned, for the first 48 hours.
- **Daily** — past 48 hours, one checkpoint per calendar day (the day's
  last), kept for a year.
- **Monthly** — past a year, one checkpoint per calendar month (the
  month's last), kept for a decade — 120 rows, ceiling rather than a
  policy anyone needs to tune soon.

The property this buys, stated precisely because it is the whole
argument: **thinning is a pure function of which rows exist and their
timestamps, so two databases that inherited byte-identical rows for a
time bucket before they diverged will independently thin that bucket to
the identical surviving hash, with no coordination between them.** A
`cp` duplicates `merkle_roots` exactly, so home and the copy agree on
every bucket that had already *closed* before the fork — everything
except the still-open bucket the fork happened inside. Home keeps
writing to that one after the fork; the copy, if it sits idle, does not;
so the two can pick different survivors for *that specific* bucket once
it finally thins. That is exactly what the 48-hour dense tier is for: it
holds the fork day open, unthinned, on both sides long enough for a
near-term drain to hit an exact match without needing convergence at
all. Once that day closes and thins, it joins the set that provably
converges — and if it happens to thin to different survivors, the
*previous* closed day did not, so discovery falls back one bucket and
costs a slightly bigger diff, never a wrong merge (the ADR's existing
"ordering is a quality choice, not a correctness one" argument, one
level up).

So the guarantee for a copy left alone for months is: the calendar
month it was forked in — or the one before, in the narrow case above —
stays named on both sides for a decade, independently, without either
file doing anything the other can see.

**Measured against a real multi-month fixture, not just arithmetic.** A
throwaway harness (`backend/fixture_months.cr`, not shipped) built two
`.burl` files sharing 31 days of history, forked with an OS-level `cp`,
then diverged independently — different notes, different edits, no
coordination — for 150 more days (6 months total) and then for 370 more
(13 months total), at a realistic 1–6 checkpoint-worthy saves per day:

| elapsed | checkpoint rows, unthinned | after this proposal's 3-pass thin |
|---|---|---|
| 6 months (day 180) | 641 (home) / 648 (copy) | 183 / 187 |
| 13 months (day 400) | 962 (home) / 939 (copy) | 372 / 375 |

Both files' post-thin row counts stayed within the tiers' own ceilings
(dense window + up to 365 daily + up to 120 monthly), not tracking
elapsed time linearly the way the unthinned column does — the divergence
between the two columns is exactly the saving the tiering buys, and it
widens as the fixture runs longer rather than narrowing.

**More importantly, discovery kept working the whole time — with zero
changes to `discover_base`.** After the 6-month thin, both files still
named 31 identical hashes (the whole pre-fork period, thinned to one
survivor per day, independently, and landing on the same 31). After the
13-month thin, the pre-fork period itself aged past the daily tier's
one-year cutoff and both files collapsed those same 31 rows to a single
shared monthly survivor — one hash, but still one, chosen identically on
both sides with no communication between them. Not a single post-fork
state ever matched, which is expected and correct: home and copy edited
disjoint content after the fork, so nothing *should* match there except
the base discovery is actually looking for. Reachable-bytes cost for the
thinned files stayed in the hundreds of KB to low single-digit MB
(753–756 KB body bytes at 13 months, this fixture's note-tree depth),
consistent with the earlier arithmetic estimate and nowhere near the
7.42 MB "keep everything" figure this ADR already rejected.

- **Why unconditional, not tied to copying or destroying anything.**
  The whole reason `cp` breaks discovery is that naming today is opt-in
  to an *action* (copy-out, delete) rather than to *time passing*. A
  `cp`'d file that both sides only ever add to needs a root named for no
  reason other than "this state existed and might get copied" — which
  is every save, not some subset of them.
- **Why a fourth kind, not more `'history'` rows.** This ADR's own
  Decision section made the promise that a `merkle_roots` row is one
  concept whose rows differ only in lifecycle, specifically to stop two
  features silently disagreeing about what a row under one `kind` means.
  `'history'`'s lifecycle is one snapshot per destructive write, kept
  flat (count- and age-bounded, no thinning) because each row is a
  specific moment someone might restore. A checkpoint's rows are
  fungible within a bucket — any one of a day's saves is as good a base
  as any other — which is exactly what thinning exploits and `'history'`
  must not have applied to it. Reusing `'history'` with a `reason`
  string to distinguish the two is the "kinds encoded in a name
  convention" shape this ADR's Decision section already rejected once,
  for the same reason: lifecycle queries become string parsing.
- **Naming point.** Wherever `publish_root!` restamps `'live'` on a
  save that changed the tree (`import.cr`'s own comment names this as
  the existing monotone-within-home point), also insert a `'checkpoint'`
  row for that hash — skipped if it equals the most recent checkpoint's
  hash, so a run of no-op saves or autosave ticks with nothing changed
  writes nothing. Cost is one `INSERT` on an already-taken write lock;
  no new lock, no new cadence to reason about.
- **Pruning, three passes instead of one.** A new
  `Merkle#prune_checkpoints!`, called from `#compact!` alongside
  `#prune_history!`, before `#gc!`, inside the same lock —
  `compact!`'s existing composition (prune, `gc!`, `VACUUM`) gains a
  fourth prune rather than a new step. Each pass is a
  keep-the-newest-per-bucket delete, expressible as one `DELETE ... WHERE
  name NOT IN (SELECT name FROM (... ROW_NUMBER() OVER (PARTITION BY
  bucket ORDER BY created_at DESC) ...) WHERE rn = 1)` per tier, same
  shape as `#prune_history!`'s existing keep-newest-N query, run three
  times with three different bucket expressions (none, `date(created_at)`,
  `strftime('%Y-%m', created_at)`) and three age cutoffs (48 hours, 1
  year, 10 years). All three bounds are named constants, overridable per
  call, exactly as `HISTORY_KEEP_COUNT`/`HISTORY_KEEP_MAX_DAYS` are —
  and, like those, starting numbers rather than ones a real multi-month
  fixture has confirmed yet.
- **What this does not change.** `discover_base`'s query already
  intersects `merkle_roots.hash` with no `kind` filter, so a checkpoint
  is discoverable the moment it exists — no change needed there.
  `REACHABLE_CTE` and `gc!` already walk every row regardless of kind —
  no change needed there either. The v8 migration's rebuild pattern for
  widening `kind`'s `CHECK` constraint (SQLite cannot `ALTER` a `CHECK`
  in place; `migrate.cr`'s `merkle_roots_new` rebuild is the precedent)
  is the shape the next migration step follows, claiming whatever
  version number is next after 8 — 7 stays reserved for the shader
  lineage per this ADR's version-numbering section.
- **What this still does not guarantee.** Two edges, both worth stating
  rather than discovering. First, the monthly tier's 10-year ceiling is
  a ceiling, not forever — a copy left untouched for a decade lands
  back in the original gap, same as `'history'`'s bounds already accept
  for undo. Second, and more likely to matter in practice: the
  convergence argument needs at least one calendar bucket that fully
  *closed* before the fork happened. A database forked in the first
  minutes of its own existence, or a `cp` whose fork day happens to be
  the only day either side ever touched it, has no already-closed bucket
  to fall back to and is exactly as exposed as the flat-window draft
  was — the dense 48-hour tier is what covers that case, and only for
  48 hours. Neither edge is closed by this proposal; both are far
  narrower than "always, unless a destructive write happened," which is
  where #195 leaves off today.
- **Alternatives considered and not preferred:**
  - *A flat count/age window, widened to cover months.* Rejected above:
    covering months at dense granularity costs what "keep every root"
    already cost and was rejected for.
  - *Checkpoint on file open (session boundaries) instead of on every
    changed save.* Fewer rows, but ties discoverability to how often a
    database is reopened rather than to how it diverges — a long single
    session that gets `cp`'d mid-session and never reopened would name
    nothing new the whole time, which is today's failure mode moved
    rather than fixed, and it does not change the tiering argument
    above, only the density of the dense tier.
  - *Coordination between the two files at drain time* (theirs sends
    home a list of roots it still holds, home widens its search to
    match) instead of both converging independently in advance.
    Rejected because it requires a channel between the two files at the
    moment of drain, which is exactly what a `cp`, a USB stick, or a
    stopped sync folder does not provide — the entire premise of #195
    is that discovery works with nothing but the two files' own
    contents, read independently.

**Shipped, 2026-08-23.** `kind = 'checkpoint'` landed via schema v11
(`merkle_roots_new` rebuild, guarded by reading the stored DDL rather
than `user_version`, per #162), `Merkle#publish_root!` checkpoints
unconditionally with hash-dedup, `Merkle#prune_checkpoints!` runs the
three-pass cascade from `Database#compact!`, and the multi-month fixture
measurement above was reproduced as a proper spec
(`merkle_spec.cr`'s `"keeps home and a 'cp'd copy naming an identical
checkpoint hash after independent thinning"`). 638 backend examples, 0
failures. The bounds (48h/365d/3650d) are still starting numbers, not
ones tuned against a fleet of real files — that tuning is future work,
not a blocker on shipping the mechanism.

**One more thing this closes than the proposal above stated**: it
interacts with `forget_copy!` more than the "does not guarantee"
paragraph above anticipated. See the earlier amendment's "cost, stated
plainly" paragraph, corrected in place — a forgotten copy can now drain
through the checkpoint tier alone, with no pin and no shared history
row required. `cli_spec.cr`'s "forget" test asserts this directly: what
used to refuse with "no common root" now drains successfully, which is
`Import.discover_base` doing exactly its job, not a leak in `forget`'s
own guarantee (which was always "stop tracking this copy as consumed,"
never "make the two files strangers").

## Amendment, 2026-08-24: `is_copy` is a side, not a flag on the file

Precondition 3 above says a copy import needs "its `published_copies`
row marked `is_copy`". The singular is the bug, and it produced two
(#218, #219).

A `.burl` copy is a `VACUUM INTO` of its source, so it inherits the
source's whole `published_copies` table, and `Database.mark_as_copy`
flips only the newly-minted id to `is_copy = 1`. A copy of a copy
therefore holds **two** `is_copy = 1` rows — its grandparent's,
inherited, and its parent's, flipped on the way out — and both are
true. It really is the copy in both lineages. `Import.read_source` read
one row, saw two, and refused `ambiguous source: 2 rows claim to be the
copy`, so a child could never drain a grandchild back (#218).

The frame was wrong, not just the count. Nothing about the file is
ambiguous, and the file was never the one being asked. **`is_copy` is
not a property of a file; it names a side of a lineage** — `0` is "I
published this copy", `1` is "I am this copy" — and a row is only
meaningful next to the database it is sitting in. So the question a
drain asks is home's, and home can answer it from its own rows alone:
*which of the lineages you claim did I publish?* That is theirs'
`is_copy = 1` rows joined against home's `is_copy = 0` ones. Whatever
is left over is a sibling or a stranger and goes to `discover_base`,
which since the amendment above is the general mechanism and not a
fallback of last resort. The `ambiguous source` refusal is gone
entirely.

The same correction has teeth on the other side, and that half is
worse (#219). Home's row for a lineage can be its own `is_copy = 1`
row — home's record of being somebody *else's* copy. `stamped_base`
and the `consumed_at`/`consumed_root` update in `apply!` keyed on
`copy_id` alone, so a drain from a plain `cp` sibling resolved home's
copy-side row, stamped it consumed and advanced `fork:<copy_id>` — the
pin that is home's only link back to the database that published it.
Nothing refused. Measured, P → publish → C, then `cp C G`:

    G -> C   ok      -- C's own fork:<id> pin advances to G's root
    C -> P   REFUSED -- fork pins disagree, no common root

One sibling drain permanently severed the child from its real parent,
and the refusal arrived at a different file, later, naming nothing that
caused it. **Every `published_copies` lookup and update in the import
path now scopes to the side it means**: `is_copy = 0` for the three
home-side ones, `is_copy = 1` for the copy-side write
`record_consumption_on_copy` makes into theirs' file.

Two consequences worth stating rather than leaving to be rediscovered.

**Selection is total, and never refuses.** At most one row can match
the join — a file's `is_copy = 1` set is one id per generation of its
own copy chain, so two of them being ids *home* minted would put home
on two branches at once — but the query orders and takes one rather
than resting on that argument, on home's own
`COALESCE(consumed_at, created_at)`: the clock beside the state that
becomes the base (`consumed_root || fork_root`), and home's clock in
both halves, for the same reason `discover_base` orders on home's
`created_at`. There is no ancestry to order by instead; `merkle_roots`
is a set of named trees with no parent links, so "whose fork root is
further along" is not a question this schema can answer.

**A copy also inherits `is_copy = 0` rows, and that is left alone.** A
copy made after its source published something carries the source's
home-side row and so claims to have published a copy it did not.
`Database#published_copies` and `#forget_copy!` already filter on
`is_copy = 0` and behave correctly on it (forgetting drops a row and a
pin that are genuinely that file's own). The one reachable effect is
that such a file can resolve a lineage its *source* published when
draining a cousin — and the base it gets is the tree the two really did
part at, correct if not always the tightest. Documented rather than
fixed; narrowing it would mean recording which database minted a row,
which is a schema change to buy a base that is already sound.

## Amendment, 2026-08-24: the stamp is a claim about trees, checked against the file presenting it

The amendment above corrected precondition 3's singular — "its
`published_copies` row" — by saying `is_copy` names a *side of a
lineage* rather than a property of a file, and that which lineage home
may act on is a question about home's rows. That is right and it is not
the whole of it. It settles a **lineage**; the stamped fast path rests
on a **file**, and #224 is the gap between them.

A lineage is a set of files. `publish_copy_to` writes one row into one
copy, and from then on every `VACUUM INTO` of that copy and every `cp`
of it carries the same row, the same `fork:<copy_id>` pin, and — after a
drain — the same `consumed_root` home wrote back through
`record_consumption_on_copy`. **Whatever home stamps into a file is
copied along with the file.** So the obvious repair, giving a copy an
identity of its own, is not a repair: the identity would be inherited
too. Two byte-identical `.burl` files are the same file, and `cp` makes
two of them.

**Home therefore cannot prove which file it published, and this ADR
should stop implying that it can.** What home can prove is which trees a
file holds — and that is sufficient, because the stamp was only ever a
claim about trees. `consumed_root` says "this lineage stands here"; the
fork pin keeps that tree reachable; the base is that tree. None of it
needs to know which file is at the door, as long as the file at the door
can be placed on the tree the record names.

Measured, both shapes on 847d684, seeded tree, an edit and a new note on
the file that drained first:

    P -publish-> C, C -save_copy_to-> G:  G->P ok, then C->P ok, G's work GONE
    P -publish-> C, cp C S:               S->P ok, then C->P ok, S's work GONE

No refusal, no conflict queued, nothing in the UI to notice. The second
drain diffed against a root the file presenting it had never held, so
everything the first one contributed read as a theirs-side deletion and
was reverted.

**Decision: `Import.read_source` gates the resolved `copy_id` on two
proofs, and failing either drops to `discover_base` rather than
refusing.**

1. **Theirs must not be provably a descendant of the copy.** Only a
   copy-out mints a `published_copies` row, and `Database.mark_as_copy`
   flips exactly the newly-minted id inside the bytes it just wrote. A
   file claiming `is_copy = 1` for a lineage home holds *no* row for was
   therefore written by a copy-out downstream of home: it is a
   grandchild, not the child. `NOT EXISTS` over all of home's rows and
   not just its `is_copy = 0` ones — a copy inherits its source's whole
   table, so the real copy of a home that is itself somebody's copy
   carries home's own `is_copy = 1` rows and must not trip this.
2. **Theirs must name the tree home recorded this lineage standing at**
   (`consumed_root || fork_root`). This is `discover_base`'s test with a
   single candidate, sound for the same reason and **named, not present
   in `objects`**, for the reason `discover_base` measures at length.

Neither gate is redundant, and the division of labour is the honest part
of the decision. Gate 1 is a proof in one direction only: it catches the
generation-2 copy *before* home's record is ever falsified, so the child
keeps the cheap stamped path afterwards. It catches a `cp` never, because
a `cp` mints nothing and leaves nothing to find. Gate 2 is what carries
that case — the sibling's drain is not detectable and is allowed to
advance the record, and gate 2 stops the *next* drain from reading it.

**Why not refuse, and why not stop advancing the record.** Refusing the
imposter would break #195: a `cp` sibling draining in is a supported
path, the content merge is correct (the base is the fork point, which is
honest), and the bug was never that it drains. Refusing on the far side
— the real copy's next drain — would be worse than the ADR's own bar, a
person told "no" about a file that is exactly what it says it is.
Declining to advance `consumed_root` on the sibling's drain was
considered and rejected as unimplementable rather than undesirable: home
cannot tell that drain from the copy's own, and an advance that only
fires when home can prove identity never fires at all.

So the record keeps its meaning — *the last state of this lineage home
consumed* — and gains a reader's obligation: **check it against the file
presenting the lineage before using it.** A record the file cannot stand
behind is not wrong, it is about somebody else, and home already has a
mechanism for a file it cannot place, which is discovery. That is also
what keeps the fix from collapsing into "always discover": when the file
*is* the one home last agreed with, it names the recorded root and the
fast path holds, which `import_spec.cr` asserts in both directions
rather than trusting.

**Consequences.**

- A lineage's stamped slot is now held by whichever file last matched
  it, and every other file in the lineage drains through discovery and
  keys its re-drains on `import:<id>:theirs` (#195). Costs a bigger diff
  and more conflicts, never a wrong merge — this ADR's existing
  "ordering is a quality choice, not a correctness one", one level up.
- `published_copies.consumed_root` can name a root the copy never held,
  and that is now a stale record rather than a trap. `forget_copy!` is
  unaffected: the row and the pin it drops are still genuinely home's.
- The advance still takes the fork tree's name off `fork:<copy_id>`, so
  a sibling that later needs the fork point relies on the checkpoint
  tier naming it — which, since v11 checkpoints every save, it does.
  Worth knowing rather than fixing here: the failure mode is a refusal
  with "no common root", not a silent merge.
- **Shipped, 2026-08-24.** 667 backend examples, 0 failures; 7 playground
  scenarios, 0 failed. `gen2-skip` asserts its aftermath — the comment
  that used to stop at "this is #224" is gone — and a seventh scenario,
  `cp-imposter`, covers the sibling shape from the publisher's end.

## Amendment, 2026-09-06: the conflict queue is a root, not a thing the pins cover

This ADR's `merge_conflicts` bullet says sides are stored as object
hashes because "the import's pins keep all three sides reachable". That
sentence is two-thirds true and shipped as though it were whole, which
is ticket [#361](https://todo.sr.ht/~ninjapanzer/burl/361).

`Import` writes two pins when it queues anything — `import:<id>:base`
and `import:<id>:theirs` — and there is no third. `mine_hash` was
reachable by *accident*: through the live tree while nobody touched the
block, and after that through the `history` root the apply retains. A
history root is pruned by policy inside `#compact!`, and that policy has
never heard of a pending conflict. So two ordinary actions — edit the
conflicted block again, then compact after retention expires — collect
the object a pending row names, and `Conflicts.pending` raises
`no object <hash>` at whoever next opens the resolver.

The claim had propagated into eight files — `conflicts.cr`, `import.cr`
(twice), `checkout.cr`, `write_conflicts.cr`, `schema.sql` (three
places), `footer.cr`, `HANDOFF.md` and this ADR — and not one copy of
it had ever been checked against `import.cr`'s actual pin site.
`README.md` states the *conclusion* without the mechanism ("all three
sides of every row still reachable"), which was false before this and
is true after, so it needed no edit. That propagation is the more
general finding, and it is a repeat of a shape this repo has hit
before: fixing one copy of a duplicated wrong list and leaving its
twin standing.

**The decision: `Merkle::REACHABLE_CTE` walks `merge_conflicts` rows
whose `resolved_at` is null, alongside `merkle_roots`.** The queue is a
second table of roots rather than a special case in the collector — the
rows are read the same way, and what they mean stays outside GC's
concern, exactly as `kind` does.

A fourth pin was the alternative and lost on three counts:

- **It has to over-retain.** Theirs has a root object; mine does not, so
  `import:<id>:mine` could only name the whole pre-import tree. Reading
  the table retains the three objects the rows actually reference.
- **It has to be retired by hand,** in
  `Conflicts.retire_pins_if_drained`. A retirement somebody forgets is
  an unbounded leak that reports as nothing at all — the failure mode
  this ADR's own fork-pin amendment already spent a round on. Reading
  the table makes `resolved_at` the retirement: a row stops holding its
  objects at the instant it stops being answerable, with no second
  bookkeeping to drift out of step.
- **It cannot express the nullable sides.** `mine_hash` is null when
  mine deleted the block and theirs edited it (deletion loses to edit);
  `base_hash` is null when the block is new on both sides. A pin for
  those rows would name something they do not reference.

What does **not** change: the two import-tied pins stay exactly as they
are. They were never redundant — they hold the base and theirs *trees*
for `Checkout.unwind_imports`, and `import:<id>:theirs` doubles as the
consumed-root record for a discovered source (#195). They are simply no
longer the only thing between a pending row and a crash.
`merge_conflicts` keeps its deliberate lack of a foreign key to
`objects`, and needs it: a resolved row's hashes must be collectable.

The sibling table is unaffected and worth saying so. `write_conflicts`
(#338) stores `theirs_text` as text precisely because nothing pinned it
— the write that lost was never applied and there is no object to name
— which means it has no #361 to have: `compact!` cannot collect a
column.

- **Shipped, 2026-09-06.** Two examples in `conflicts_spec.cr`: a
  pending row read back across four `compact!` cycles with history and
  checkpoints backdated to 2000, and a resolved row's `mine_hash`
  object gone from `objects` after the next one. Measured both ways on
  one tree: **1091 examples, 1 failure and 1 error before the walk
  changed** (the error being the ticket's own
  `no object <hash>` out of `Merkle#block_object`), **1091 examples, 0
  failures, 0 errors after**.

## Amendment, 2026-09-06: a consumed record is not a conflict pin

The amendment directly above states that the two import-tied pins stay
exactly as they are, and that "`import:<id>:theirs` doubles as the
consumed-root record for a discovered source (#195)". The doubling is
the bug, and it is ticket
[#375](https://todo.sr.ht/~ninjapanzer/burl/375).

`Conflicts.retire_pins_if_drained` unpins `import:<id>:base` and
`import:<id>:theirs` once the last row of that import resolves, which is
correct about conflicts and was never told about #195. So for the one
shape where the two lifetimes overlap -- a **discovered** source
(`copy_id` nil) whose drain **queued** at least one conflict, all of
them since **resolved** -- answering the last question deleted the only
name home had for theirs' drained tree. `discover_base` then fell back
to an older shared root, `.prepare` could not reach the `imports` row
that would have said "consumed", and the next drain of the same bytes
replayed the merge and re-queued a conflict somebody had already
answered. Reproduced before it was fixed; the example is
`import_spec.cr`'s "375: resolving the conflicts does not spend a
discovered source's record".

**The `imports` row was not enough on its own**, which is the part that
looks like it should have been. `imports.theirs_root` does record what
was drained, and `.prepare` does read it -- but only inside
`if source.theirs_root == base`, and `base` comes from `discover_base`,
which reads *names*. The row can only be consulted once the name has
already done its work. Keying `nothing_to_do` off the row instead was
considered and is worse: the `imports` row deliberately survives a
revert, as provenance of something that happened, so a source would stop
being re-drainable after the revert that exists to make it re-drainable.

**The decision: the discovery record gets its own name,
`import:<id>:consumed`.** The alternative -- teach
`retire_pins_if_drained` to read `imports.copy_id` and keep
`import:<id>:theirs` when the source was discovered -- is three lines
and leaves one row meaning two things whose ends do not coincide. This
ADR has spent two amendments on exactly that class of mistake (a fork
pin nobody retired; a claim about pins that covered two of three sides),
and both were cheap to write and expensive to find. A second name makes
the two lifetimes separately statable, separately retirable, and visible
to anyone reading `merkle_roots` in `sqlite3`.

**The lifetimes, stated because the absence of this list is what caused
the bug.**

- `fork:<copy_id>` -- a stamped lineage's consumed record. Lives until
  the next drain of that lineage advances it, or `forget_copy!` drops
  it. Retired by `Import.apply!`'s advance.
- `import:<id>:consumed` -- a discovered source's consumed record, and
  the *only* name under which one is written. Lives until that import is
  unwound. Retired by `Checkout.unwind_imports`, and by nothing else --
  not by conflict resolution, which is the whole of this amendment.
- `import:<id>:base`, `import:<id>:theirs` -- the base and theirs trees
  `Checkout.unwind_imports` needs, written only when the import queued
  something. Live until the import's last conflict resolves. Retired by
  `Conflicts.retire_pins_if_drained`, or earlier by
  `Checkout.unwind_imports`.

**And what happens if nobody retires `:consumed`** -- the question #361
made this ADR ask of every new pin, since a pin needing hand-retirement
is an unbounded leak that reports as nothing. Nobody has to: it is not
bookkeeping *about* a fact, it **is** the fact, so it lives exactly as
long as what it states. One pinned root per discovered drain, retained
for the same reason and on the same terms as `fork:<copy_id>` for a
stamped one -- and unlike a fork pin, there is no lineage to forget it
from, so there is no `forget` verb it is missing. What it is not is a
fourth hazard of the #361 kind: it names a root object, not a whole
tree kept alive on somebody's behalf.

Two consequences supersede sentences above. This amendment's predecessor
says `import:<id>:theirs` "doubles as the consumed-root record for a
discovered source"; it no longer does. The #195 amendment says the apply
"pins theirs' drained root under `import:<id>:theirs` -- ... which is
why it is that name: a reverted discovered import has to become
re-drainable exactly as a stamped one does"; the re-drainability
argument still holds and is now carried by `unwind_imports` deleting all
three names rather than by a shared one. The #224 amendment's "keys its
re-drains on `import:<id>:theirs`" reads `import:<id>:consumed`.

The schema is untouched: `kind = 'pin'` already covers it, and
`merkle_roots` is keyed on `name`.

- **Shipped, 2026-09-06.** Two examples in `import_spec.cr`, measured on
  one tree with only the fix between them: **1145 examples, 1 failure
  before** (`again.nothing_to_do` false — the second drain of the same
  `cp` replaying a merge it had already done), **1145 examples, 0
  failures, 0 errors after**. The second example is the revert half, and
  it passed *before* the fix as well: sharing the name gave it away for
  free, which is exactly why nothing was watching the other retirement.

## Amendment, 2026-09-07: base ordering was a correctness choice after all

Ticket #430. The 2026-08-23 amendment above said ordering the shared
roots was a matter of quality — every candidate is a tree both files
genuinely held, so an older base costs a bigger diff and more conflicts,
"never a wrong merge" — and in its last sentence named the way to order
badly: a conflicted import's `import:<id>:base` pin, whose `created_at`
is the *import's* clock over an *older* tree, because `Merkle#pin!`
restamps that column on every write. The counterexample was written
down beside the claim and read as a footnote to it.

**An older base is not merely a bigger diff.** Deletion-loses-to-edit is
decided against the base, at both tiers (`Import::Plan#plan`'s
`.removed?` branch, and `#merge_blocks`' final `else`). With an older
base, every note home touched between the two candidate trees reads as
"mine changed since base" — so a deletion the other side made of one of
those notes is discarded, no conflict is queued, and neither side says
anything. Reproduced, and this is `backend/spec/import_spec.cr`'s "430:"
example: publish a copy at T0, edit home to T1, `cp` a second copy
there, drain the first back with a conflict (which writes the pin),
delete on the second a note home changed in between, drain it. The note
survives with `conflict_count == 0`.

### The rule

`Import.discover_base` and `Import.shared_base` both read
`Merkle#named_trees`: one row per hash, newest first by the newest row
naming that hash, **with `import:<id>:base` pins not voting**. That pin
is the only row in the table whose clock is a claim about the past.
Every other writer names the tree that was current for it —
`publish_root!` and `#checkpoint!` the tree just saved, `#retain!` the
live tree about to be orphaned, and the drain's
`fork:`/`:consumed`/`:theirs` pins the tree the two sides just agreed
on. A tree whose only row is a base pin keeps that row's clock rather
than being dropped: it is still a tree both files held, and losing the
candidate would turn a merge into a refusal.

### Two rules that were tried and are wrong, both measured

*Rank a hash by its earliest row.* The obvious restamp-proof key, and it
broke two unrelated examples in `import_spec.cr`. **Trees recur**:
hashes are content-addressed, so a database that deletes what it added
is back at a hash it already passed through, and `Checkout.revert!` is
that on purpose. In "does not re-apply a discovered source drained once
already" the copy's deletion lands home on a tree it held four writes
earlier, the fork point outranks it, and the re-drain gate — which needs
theirs' drained root to *be* the base — stops firing.

*Rank home-authored kinds above pins.* Also wrong, for a state that
exists: after a stamped copy is drained, `Import.apply!` advances
`fork:<copy_id>` onto theirs' drained root, and when the merge result
differs from it that pin is the **only** row home holds for that tree —
measured, no `checkpoint`, no `live`, no `history`. A copy of that copy
shares exactly that tree and it is the right base for draining it;
stepping back to the fork point is #430 through a different door.

### What is not fixed here

`created_at` is millisecond-precision `strftime`, so two trees named in
one millisecond tie, and `rowid` only makes that deterministic (it is
insertion order among surviving rows; `VACUUM` and `VACUUM INTO`
preserve it, measured). Two trees home really did name in one
millisecond have no order between them. The same coarse clock is ticket
#381 — `prune_checkpoints!` misses same-millisecond rows — a different
question about the same column, and neither fix settles the other.

### The choice is now visible

Because it can be wrong, a person has to be able to see it.
`Import::Report` carries `base_name`, `base_kind` and `base_created_at`
beside `base_root`; `burl import --dry-run` prints them under the hash
line and `burl_merge_report` emits them. A hash cannot be argued with —
a wrong base and a right one print the same twelve characters — and
`kind` is the half that carries the suspicion: a `checkpoint` is a tree
home saved, a `pin` is one an import or a copy-out named.

## Amendment, 2026-09-08: a consumed record advances, or ages out

Ticket [#392](https://todo.sr.ht/~ninjapanzer/burl/392). The amendment
two above ends by asking #361's question of `import:<id>:consumed` --
what happens if nobody retires it -- and answers "nobody has to", on the
grounds that the record is not bookkeeping *about* a fact but **is** the
fact, so it lives exactly as long as what it states. It then adds, in
the same paragraph, that it "is not a fourth hazard of the #361 kind: it
names a root object, not a whole tree kept alive on somebody's behalf."

**That last sentence is false and it is the whole ticket.** A pinned
root is a garbage-collection root; naming a root object is exactly how
a whole tree is kept alive. So "one pinned root per discovered drain"
is one *retained tree* per drain, and a `cp` workflow draining the same
file daily does not accrete a row a day, it accretes a tree a day,
permanently, while `Database#compact!` quietly loses the ability to
reclaim anything those trees reach and reports nothing.

The first half of the answer is still right, and it is what makes this
hard: the record cannot be retired at the moment of consumption, because
that is #375 -- delete the name and `discover_base` cannot find the
consumed root, so the next drain replays a merge it already did and
re-queues conflicts somebody already answered.

### What was missing was that the fact advances

`fork:<copy_id>` has no such problem because it moves: one row per
lineage, advanced by `Import.apply!`. A discovered source was taken to
have no lineage key -- that being what makes it discovered -- so neither
mechanism seemed available.

It does have one, derived rather than stamped: **the tree it was last
drained at.** That is not a new invention, it is what this ADR has
called the discovered source's key since #195 ("the tree is the key
instead"), and it is what `discover_base` resolves a drain's `base` to,
on the same "a tree both files name" test that makes any base honest. So
a `base` that *is* a consumed record is **this source's previous
record**, and the record written now states the same fact about a later
tree. Nothing is retired at the moment of consumption; one record is
superseded by its successor, exactly as the fork pin advances.

### Paul's decision, 2026-09-08 (note 79, Q6): both halves

- **Advance where the source is identifiable.** The next drain replaces
  the previous consumed record. One tree per source rather than one per
  drain.
- **Age out where it is not.** A source that never comes back has
  nothing to supersede its record, so those are pruned on
  `Database::CONSUMED_KEEP_DAYS`, **the same number as
  `CHECKPOINT_DAILY_KEEP_DAYS`**. Past that window the checkpoints such
  a drain would fall back to are themselves down to one a month, so a
  record older than it is outliving the granularity of the history it
  exists to improve on. That is what makes the bound predictable rather
  than tuned.

The cost, stated because it is real and was accepted: a copy returning
after longer than the window re-drains from the fork point and re-asks a
conflict it once answered. Bounded re-asking is the price of bounded
garbage, and it can only bite the population that had no identity to
advance -- an advancing record is restamped by `#pin!` on every drain,
so its clock reads "when this source was last seen" and the window never
starts running.

**A sibling left behind is the advance's cost, and it is not a new
one.** A `cp` of the source taken before the superseded drain comes back
to a home that no longer names its tree, and drains from an older base.
That is precisely what advancing `fork:<copy_id>` already does to a
stamped lineage's siblings (the #218 and #224 amendments above), and it
is accepted here for the same reason. It is also *consistent* rather
than merely tolerated: under tree identity, a file standing at a
superseded tree is the same source, and merging their records is what
the key means.

### The revert half changes verb

`Checkout.unwind_imports` deleted `import:<id>:consumed`, and that was
right while every drain left a record of its own -- this import's went,
the previous drain's stood. With one advancing record a deletion would
take the previous drain's fact with it, sending the next drain back past
work it had already done: #375 through the revert door. So it **rewinds
to `base`** when `base` is a tree some earlier discovered drain
consumed, and deletes when it is not, because then this import was the
source's first drain and there is nothing behind it. The `imports` table
answers which -- legitimately, because #375's warning is that
`imports.theirs_root` cannot *find* a base, and this is a decision made
with the name already in hand.

### Lifetimes, restated

- `fork:<copy_id>` -- a stamped lineage's consumed record. Until the
  next drain of that lineage advances it, or `forget_copy!` drops it.
- `import:<id>:consumed` -- a discovered source's consumed record. Until
  the next drain of the same source supersedes it, that import is
  unwound, or `CONSUMED_KEEP_DAYS` passes with neither happening.
  Retired by `Import.apply!`'s advance, `Checkout.unwind_imports`'
  rewind, and `Merkle#prune_consumed_records!`.
- `import:<id>:base`, `import:<id>:theirs` -- unchanged. Until the
  import's last conflict resolves.

### What this does not do

**It repairs no existing pin.** The advance supersedes the record a
drain's `base` names, and a pre-#392 chain's older records sit at trees
that are nobody's base any more, so nothing will ever supersede them.
They are cleared by the age bound and by nothing faster. A file carrying
a long accumulated chain therefore keeps it for up to
`CONSUMED_KEEP_DAYS` -- growth stops immediately, the backlog drains
slowly. Measured on this repo's own `burl.burl`: zero `import:%`
records and zero `imports` rows, so the backlog there is empty and the
ticket's cost was always about the `cp` workflow rather than this file.

The schema is untouched, again: `kind = 'pin'` still covers it and the
name is still where the fact lives.
## More information

- Tickets: [#153](https://todo.sr.ht/~ninjapanzer/burl/153) (retention,
  revert), [#149](https://todo.sr.ht/~ninjapanzer/burl/149)
  (reintegration), [#60](https://todo.sr.ht/~ninjapanzer/burl/60)
  (attachments, still excluded from the hash and from all of this),
  [#218](https://todo.sr.ht/~ninjapanzer/burl/218) and
  [#219](https://todo.sr.ht/~ninjapanzer/burl/219) (`is_copy` is a
  side, not a flag),
  [#224](https://todo.sr.ht/~ninjapanzer/burl/224) (the stamp is a
  claim about trees, checked against the file presenting it), and
  [#361](https://todo.sr.ht/~ninjapanzer/burl/361) (the conflict queue
  is a root), [#375](https://todo.sr.ht/~ninjapanzer/burl/375) (a
  consumed record is not a conflict pin), and
  [#430](https://todo.sr.ht/~ninjapanzer/burl/430) (base ordering was a
  correctness choice after all — the last amendment).
- ADR-0016 §6 and its addendum are the substrate; ADR-0014 owns
  `compact!`; ADR-0017 owns `publish_copy_to` and is why reintegration
  reads only published copies.
- The working plan and task lists live in the repo's `burl.burl` under
  *History and undelete (#153)* and *Reintegration (#149)*.

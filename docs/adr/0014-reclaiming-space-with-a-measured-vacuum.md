# 0014. Reclaiming freed space with a measured full VACUUM

## Status

Accepted — 2026-08-11.

## Context

[0011](0011-sqlite-lean-tail-polyglot.md) made a `.burl` a SQLite database
with a derived ZIP tail appended, and gave `Database#save` an iron rule:
checkpoint the WAL, truncate the file to the database's true size, append
a fresh tail. "True size" there is `page_count * page_size`.

That definition has a hole in it, reported as ticket #15 by using burl
rather than by reading it: **add an attachment, remove it again, and the
file never shrinks.** `Attachments#remove` deletes the `sqlar` row (or the
`files`/`file_chunks` rows), SQLite frees those pages onto its freelist,
and `page_count` *counts freelist pages*. So `#save`'s truncate is a no-op
with respect to every byte the removal freed. A 40 MB attachment added and
removed leaves a 40 MB `.burl` forever, however many times it is saved.

Nothing is corrupt and nothing leaks logically — the space is reusable by
the same database, and a later attachment of similar size costs no new
bytes. What is wrong is what the user sees: a personal knowledge base that
only ever grows, and a "Save a copy..." (`VACUUM INTO`) that silently
produces a much smaller file than the original. That asymmetry was the
same bug seen from the other side.

Two mechanisms can give the space back, and they are usually presented as
alternatives:

- **A full `VACUUM`.** Rewrites the whole database through a temporary
  file, returning everything. Needs room for a second copy, blocks writers
  while it runs, and cannot run inside a transaction.
- **`PRAGMA auto_vacuum = INCREMENTAL` plus chunked
  `PRAGMA incremental_vacuum(N)` calls.** Cheap, interruptible, and much
  better suited to a 60fps frame loop.

They are not alternatives here. `auto_vacuum` can only be set *before* a
database's first table is created, so every `.burl` that already exists —
every one this project has ever written — can adopt it only by being fully
vacuumed first. The full vacuum is the prerequisite for the incremental
one, and it is the only one of the two that helps a file already on disk.

`auto_vacuum = FULL` is additionally hazardous for this format: it shrinks
the file at commit time, which would truncate an appended ZIP tail at a
moment nothing is watching. The tail is disposable and `#save` rebuilds
it, but a format whose trailing bytes disappear on an unrelated commit is
a worse thing to reason about than one where every rewrite goes through a
single method.

## Decision

**`Database#compact!` = full `VACUUM` followed by the ordinary `#save`,
triggered by a measurement rather than by an event, on the autosave tier.**

- `#reclaimable_bytes` is `freelist_count * page_size` — two header
  PRAGMAs, no scan.
- `#needs_compaction?` requires **both** a byte floor (1 MiB, so a
  session's worth of note edits never triggers a rewrite) **and** a share
  of the file (25%, so a large database carrying a little slack is left
  alone). It answers `false` for a database with nothing at `path`, so an
  in-memory session is never asked to compact.
- `#compact!` ends in `#save` and that is not a convenience: `VACUUM`
  reshapes the database, which invalidates the tail, and in WAL mode the
  file does not shrink at all until something checkpoints. `#save` is that
  something. A bare `VACUUM` would leave a `.burl` that is no longer a
  polyglot.
- The UI runs it from the **announced** autosave write
  (`App#save_or_compact!`), which is already on screen as
  `writing N.N MB...` a frame before the write happens, and from
  `#shutdown!` when `save_on_close` allows a write — the exit covers
  "removed an attachment, pressed Ctrl+S, quit", which leaves a clean
  autosaver and a bloated file. Ctrl+S itself stays a plain `#save`: it is
  documented as immediate and has no announcement to hide a rewrite
  behind.

Because the trigger is a measurement of the file's *state* rather than a
reaction to a removal, missing a chance to compact is harmless — the next
autosave that finds the file bloated will do it, this session or a later
one.

## Consequences

Measured on this host (`backend/db/compact_perf_bench.cr`, a 500-note
database with ~10 MB of small attachments plus one 40 MB attachment that
is then removed):

| | file | time |
|---|---|---|
| plain `#save` after the removal | 50.9 MB (40.0 MB of nothing) | 3.7 ms |
| `#compact!` | 10.8 MB (40.0 MB given back) | 37.8 ms |
| `#compact!` again, nothing to reclaim | 10.8 MB | 28.9 ms |

So compaction costs roughly two frames at 60fps on a database this size,
and it is a function of what *survives*, not of the hole being closed —
which is why the third row is nearly as expensive as the second, and why
`#needs_compaction?` gating it is load-bearing rather than an
optimisation. A version of this that compacted on every save would pay
~29 ms per autosave forever to reclaim nothing.

Accepted costs:

- A visible hitch, once, on the autosave following a large removal. It is
  announced, it is bounded by the surviving content, and it does not
  repeat — after compaction the freelist is empty and the trigger is
  false.
- Peak disk use during the rewrite is roughly twice the database size
  (SQLite's temporary file lands in `SQLITE_TMPDIR`/`TMPDIR`). A machine
  too full to hold a second copy will fail the vacuum; the database is
  unharmed, since `VACUUM` is atomic.
- Very large databases would eventually make one full vacuum too coarse.
  That is when `auto_vacuum = INCREMENTAL` becomes worth adopting — and by
  then every `.burl` can adopt it, because this ADR gives them all a
  vacuum to adopt it during.

## Amendment, 2026-11-25: should the space a VACUUM would reclaim count toward the trigger?

Status of this amendment: **accepted**. Nothing here is built, because
the ruling is to leave the gate as it is. Paul answered REVIEW 1821 on
2026-11-25 (plan 247, S3): "(Recommended) (c) Leave the gate as it is".

### The question

The gate above counts two things: the freelist, and Merkle objects
nothing names (`garbage_bytes`). It does not count the slack inside
pages that are in use. A full `VACUUM` repacks those pages, so it gives
back bytes the gate never sees. Should the gate count them, so a
notebook whose only bloat is slack still compacts?

### What a VACUUM reclaims today (measured 2026-11-25)

Each row is a `sqlite3 -readonly ... ".backup"` copy of a notebook in
this repo, deleted afterwards. The live files were never written. `sqlite3`
ran `VACUUM` once on the copy, on the laptop, warm cache, load average 0.8.
"Gate sees" is `burl-backend stats` (v1.78.0) on the copy before the
VACUUM.

| copy | before | freelist | unreachable garbage | share | gate says | after `VACUUM` | reclaimed | time |
|---|---|---|---|---|---|---|---|---|
| `burl.burl`, schema 37 | 360,816,640 B | 0 | 10,623,235 B | 2.9% | no | 355,586,048 B | **5,230,592 B (1.45%)** | 1.07 s |
| `plantuml/plantuml.burl` | 97,214,464 B | 2,191,360 B | 3,759,807 B | 6.1% | no | 92,872,704 B | 4,341,760 B (4.5%), of which 2,150,400 B is page fill | 0.26 s |
| `burl-light.burl` | 26,456,064 B | not read | not read | not read | not read | 26,447,872 B | 8,192 B (0.03%) | 0.08 s |

Three things in that table matter for the decision.

- **The figure relayed from the 2026-11-24 audit, -15.8 MB (3.9%) on a
  405 MB copy, does not hold today.** On a 361 MB copy with an empty
  freelist the page-fill reclaim is 5.2 MB. I did not find out why the
  two differ. One reading, not checked, is that the notebook was
  rewritten in between (it is 44 MB smaller). If so, the slack grows
  back as edits arrive and the figure moves with how long since the
  last rewrite.
- **Most of the slack cannot be reclaimed.** The `burl.burl` copy held
  11,475,503 B of unused page space (`dbstat`, 3.2% of the file) before
  the VACUUM and 6,260,259 B (1.8%) after it. A VACUUM packs pages but
  leaves hash-keyed b-trees about a fifth empty. A second VACUUM
  reclaimed nothing and took 1.47 s.
- **Neither existing rule fires.** The share rule needs 25% and the size
  rule 50 MiB (`COMPACT_MIN_RATIO`, `COMPACT_SIZE_BYTES`). Page fill
  here is 1.45% and 5.2 MB, so counting it alone fires neither.

What a compaction costs on the `burl.burl` copy: the VACUUM alone took
1.07 s, about 3 ms per MB, against the 38 ms for 10.8 MB this ADR
measured in 2026-08. It needs a second copy of the file in the temp
directory while it runs (about 360 MB). `#compact!` also runs the
checkpoint cascade, `gc!` and the FTS `optimize` (163 ms on the
2026-11-24 copy) before the VACUUM. I did not time the whole of it,
because that needs a build and this unit builds nothing.

Who waits while it runs:

- **burl-ui:** `#compact!` runs on the UI thread, from the announced
  autosave write or from shutdown (`ui/src/burl_ui/app.cr`, `save_or_compact!`
  and the walking ask at shutdown). The window does not draw for the
  whole rewrite: about a second at this size, and growing with the file.
- **The router:** a compaction on stop, or `router compact`, freezes
  every notebook the router serves, because it is one thread. A request
  that arrives meanwhile is answered afterward (plan 280, `6645ba3a1`).

### Options

**(a) The gate counts page-fill slack.**

- *Cost.* A measurement the gate does not have. `dbstat` reads every
  page: 0.10 s on the 355 MB copy with a warm cache, more on a cold
  one. That is fine on the shutdown ask and far too slow for the
  autosave tick, which today answers from two header reads. It also
  needs a floor: the count is the unused bytes *minus what a VACUUM
  cannot remove*, and that floor (6.3 MB here) is only known after a
  VACUUM. Without it the gate would fire again after every compaction.
  This is the trap this ADR already names: a gate that compacts to
  reclaim nothing pays the whole rewrite each time.
- *Buys.* A notebook whose only bloat is slack would compact. Today
  that is 5.2 MB of 361 MB.
- *Fails.* On every notebook measured, it fires nothing at the current
  thresholds. To fire on 1.45% it would need a lower ratio, and a lower
  ratio makes a 1+ s whole-file rewrite, on the UI thread or the router
  thread, routine for a few megabytes.

**(b) A manual "Compact" row instead.**

- *Cost.* One row in the UI (it needs a wireframe before any code, per the
  Product guidance) and one call to the existing `#compact!`. The same
  freeze as above, but chosen by a person who sees it begin. The router
  already has the equivalent: `burl-backend router compact --force`.
- *Buys.* A person can reclaim page fill, unreachable garbage and the FTS
  merge when they decide it is worth about a second, without the gate
  guessing. No new measurement, no floor, no loop.
- *Fails.* Nobody is asked. A notebook that is never compacted by hand
  stays at whatever the two rules let it reach. The row is also a new
  control to keep correct for a reclaim of about 1.5%.

**(c) Leave the gate as it is.**

- *Cost.* About 1.5% of a large notebook stays as slack until the share or
  size rule fires for another reason, and then it is reclaimed for free
  by the same VACUUM. `router compact --force` stays available.
- *Buys.* No new code and no new measurement on the autosave path. No new
  way to freeze the window or the router for a small gain.
- *Fails.* The reader who wants the last 5 MB back has to ask the router
  from a terminal.

### Recommendation

**(c).** The reclaim is 1.45% on the notebook this was meant for (not
the 3.9% relayed), most of the slack is not reclaimable at all, and
counting it would either fire nothing or put a 1+ s rewrite behind a
few megabytes. Revisit (b) only if a person asks for a way to compact
without a terminal; it needs a wireframe first.

### What does not change

The Decision above stands: `#needs_compaction?` is a measurement of
state, `#compact!` is a `VACUUM` followed by `#save`, and the UI runs
it from the announced autosave write and from shutdown. The size rule
added on 2026-11-24 (`COMPACT_SIZE_BYTES`, REVIEW 1762 G) is
unchanged.

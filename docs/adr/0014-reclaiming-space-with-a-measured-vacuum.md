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

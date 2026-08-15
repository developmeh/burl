# 0017. An atomic publication, because `#save` cannot be one

## Status

Accepted — 2026-08-15.

## Context

[0016](0016-sync-stable-ids-and-content-blocks.md) part 7 names one piece
of work as worth doing before any sync transport exists:

> Independent of all of it, and worth doing first: **make `#save` atomic to
> an outside observer** (write-and-rename, or a tail-first ordering). That
> alone makes plain `rsync` and a Drive folder dramatically less dangerous.

Filed as [#50](https://todo.sr.ht/~ninjapanzer/burl/50). The hazard is
[0011](0011-sqlite-lean-tail-polyglot.md)'s save: checkpoint the WAL, read
`page_count`, truncate the file to `page_count * page_size`, append a fresh
ZIP tail. [0015](0015-mcp-server-and-two-writer-burl.md)'s `flock` and
`wal_autocheckpoint=0` serialise that sequence against the *other writer*.
They say nothing to a third party — `rsync`, a Drive client, a backup
daemon, `cp` — which holds no lock, reads the file over many syscalls, and
ships whatever it saw.

### The window is real, and it starts earlier than the ticket says

Measured rather than reasoned about, with a real `cp` subprocess copying a
20.6 MB `.burl` in a loop while 300 saves ran against it — the same
`cp`-subprocess harness `backend/spec/atomic_save_spec.cr` now points at
`#publish_copy_to`, aimed at `#save` instead. One representative run of
three:

| observer's verdict on the copy | count |
|-----|-----|
| valid polyglot | 71 |
| valid SQLite, tail missing or truncated | 30 |
| bytes past the database are not a readable ZIP | 1 |

**Roughly one copy in three, taken during a save loop, was torn** (31/102,
30/99, 26/102 across three runs). Not a theoretical race — the first run
found it.

It also located the window more precisely than #50 or 0016 did. Both
describe it as "between the truncate and the append". It opens at the
**checkpoint**: a checkpoint writes fresh pages into the main file, and any
of them past the old database size land on top of the old tail. The
`tail_entries` walk — reading every note body, by far the slowest step —
was sitting *inside* that window for no reason, since it reads committed
data through the connection and a checkpoint does not change what it sees.

### Why the obvious fix is the wrong one

Naive write-and-rename swaps the inode under a live SQLite handle. The
`-wal` and `-shm` files are named from the *path*, and SQLite's shared
memory and locking are keyed to the file it has **open**:

- The writer's connection keeps writing to an inode nothing links to any
  more, while its `-wal` stays at the path beside the new file.
- The next process to open the path finds a `-wal` describing pages of a
  database that is no longer there, and recovers it onto the new one.
- Two processes with two different inodes for one path do not share
  SQLite's locks at all, so [0015](0015-mcp-server-and-two-writer-burl.md)'s
  two-writer model stops being merely unprotected and becomes actively
  wrong.

Surviving that means every writer reopening its pool after every save —
and *every* writer, not just the one that did it. `burl-mcp` has no way to
be told. The cost is the smaller objection and still a real one: rebuilding
the file per save is a whole-database copy, 35–44 ms on a 39 MB `.burl`
against 1.7 ms for the save it would replace.

### And why the less obvious fix does not exist

A ZIP is found by scanning **backward** from the end of the file for the
End Of Central Directory record. So the last bytes of a `.burl` are exactly
the bytes that must change on every save, and no ordering of in-place
writes leaves every intermediate state readable:

- Append the new tail beyond the old one and the file, while growing, ends
  mid-record — no EOCD at the end, no ZIP.
- Write the new tail first and truncate afterwards and the *old* EOCD is
  still further out, so a backward scan finds it and rebases every offset
  against the wrong archive start.
- Leave the old tail in place and the checkpoint overwrites its front
  anyway.

There is one POSIX primitive that changes what a path holds in a single
step, and it is `rename(2)`. Everything else is a sequence.

### The claim that does not survive contact

0016 part 7 says an atomic save "alone makes plain `rsync` and a Drive
folder dramatically less dangerous". Half of that is wrong, and it is worth
recording *why* rather than quietly not doing it.

An observer copying a 39 MB file issues thousands of reads. Even if every
individual write it races were atomic, the file it is reading **changes
between its reads** — the copy can hold the first half of one generation
and the second half of the next, which is a torn file assembled entirely
out of untorn writes. Writer-side atomicity is not sufficient for a
whole-file reader; what a whole-file reader needs is a file that **stops
changing**, which on POSIX means an inode nobody will write to again.

That is the property this ADR is actually about, and `#save` cannot have
it: `#save`'s entire job is to keep one long-lived file up to date under a
connection that has it open.

## Decision

**1. `Database#publish_copy_to(path)` — a complete `.burl` published
atomically, at a path that is not the live one.**

`VACUUM INTO` a hidden sibling temporary, append the same lean tail `#save`
writes, `fsync`, `rename(2)` into place. Every publication is a new inode,
so an observer either opens the old file or the new one, and whichever it
opens will not change under it. The temporary is a sibling because a rename
across filesystems is a copy and not atomic, and dot-prefixed because the
directory being published into is by assumption one something else watches.

`VACUUM INTO` rather than "close, copy, reopen" for the reason
`#save_copy_to` already uses it (its own comment, and `HANDOFF.md`): it
writes a fresh database from a read transaction on the **live** connection,
sees committed WAL content without a checkpoint, and leaves `@path`, the
WAL, the pool and the running app untouched. The two methods now share one
private writer, so a backup and a published snapshot cannot drift into
being two different documents.

This is the answer to "make save atomic to an outside observer", relocated:
the observer is pointed at a path only burl publishes to, and the live
`.burl` stops being sync's business. It is one-way. Copying a `.burl` *back*
over a live one is not sync and none of this makes it safe
([0016](0016-sync-stable-ids-and-content-blocks.md)).

**2. `#save` stays an in-place rewrite, with the window as short and as
rare as it can be made.**

- **The tail is built before the checkpoint.** Same output, and the
  slowest step is no longer inside the window. Measured with the same `cp`
  probe on the same file, three runs each way: torn copies fell from
  31/102, 30/99, 26/102 to 13/86, 17/96, 23/94 — about 29% to about 19%.
  A real reduction and nowhere near a fix, which is the point: this is
  worth doing because it is free, not because it makes the live file safe
  to sync.
- **A save that would write bytes already on disk writes nothing.**
  Guarded on three conditions, all necessary: the WAL is empty (so every
  committed page is already in the main file — an attachment changes no
  tail byte, and skipping *that* save would leave the `.burl` behind its
  own WAL, breaking 0015's promise that the file alone is complete the
  moment a save returns), the file is exactly `true_size + tail.size` long,
  and the bytes past `true_size` are the tail just built. With all three
  true the full sequence is provably a no-op.
- **The tail's timestamp comes from the newest `updated_at`, not the
  clock.** Required for the point above to ever fire — with a wall-clock
  DOS timestamp, identical notes produced different bytes every second —
  and the better answer anyway: "when were these notes last touched" is
  what a date on an extracted file should mean, not "when did an autosave
  tick".

  Idle `.burl` bytes now stop changing entirely, which is what a sync
  client watching the live file actually needs from `#save`: no mtime
  change, no upload, no window.
- **`page_count` is still read *after* the checkpoint.** Reading it first
  would be a data-loss bug, not a nicety: a commit from the other writer
  landing in between would be flushed by our own `TRUNCATE` checkpoint
  (which resets the WAL) and then cut off the end of the file by a truncate
  sized before it existed, leaving a header claiming pages the file no
  longer holds. Read after, a late commit costs at worst a tail sitting
  past the size the header declares — which every ZIP reader rebases
  around and SQLite never looks at.

**3. Nothing about the `flock` or `wal_autocheckpoint=0` changes.** Their
role is identical: they serialise the two local writers around the one
sequence that reaches past SQLite. `#publish_copy_to` takes neither, and
deliberately — it never touches `@path`, and taking the exclusive lock
would block the other writer's save for the length of a whole-database
copy. `backend/spec/concurrency_spec.cr` is untouched.

### Rejected: an explicit export *instead of* touching `#save` at all

The smallest honest answer, and it was close. What decided against it is
that the two `#save` changes cost nothing (a save that changes something
runs the same three steps in a better order; one that changes nothing runs
none of them, in 0.8 ms) and they are what makes a `.burl` sitting in a
Drive folder — which people will do whether or not this ADR blesses it —
quiet while nobody is editing.

### Rejected: reopening the pool after a write-and-rename

Covered above: it does not survive the second writer, who is never told.

### Rejected: a lock file, or asking sync clients to cooperate

`flock` is advisory and no sync client takes it. A sidecar lock file is a
second file against [0010](0010-single-portable-file.md)'s whole premise,
and would still be ignored.

## Consequences

- **`.burl` files are now byte-stable when nothing changes**, and the tail
  is a pure function of the notes: two devices holding the same notes
  produce the same tail bytes (the database half in front of it stays
  SQLite's business). A small down payment on 0016's Merkle work, and an
  immediate win for `rsync`'s delta transfer.
- **Publishing costs a full copy**: 35 ms for the first publication of a
  39 MB database and 44 ms to replace one, against 1.7 ms for a
  steady-state save. It is an explicit, occasional operation — a menu
  entry or a sync tick — never a per-edit one.
- **A publication holds a read transaction for its duration**, so a save
  from the other writer landing inside it may find its `TRUNCATE`
  checkpoint returns busy and leaves the WAL in place. The file stays a
  valid polyglot, stale by those frames, and the next save clears it.
- **Nothing in `ui/` calls it yet.** The backend surface and its guarantee
  land here; a "Publish a copy…"/sync-folder setting is separate work with
  its own UI questions (where, how often, what the footer says).
- **The residual exposure is documented, not fixed.** A sync client
  pointed at the *live* `.burl` can still catch a save that had real work
  to do. That is now a known and measured property of `#save`, with a
  supported alternative, rather than an unexamined one.
- **0016 part 7's suggestion is superseded in its detail** — write-and-
  rename of the live file is unsafe, and no reordering closes the window —
  while its instinct holds: this is worth having before any transport
  exists, and it is what makes a Drive folder dramatically less dangerous.

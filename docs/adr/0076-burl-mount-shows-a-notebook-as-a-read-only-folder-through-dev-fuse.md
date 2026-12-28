# 0076. burl-mount shows a notebook as a read-only folder through /dev/fuse

## Status

**Proposed -- 2026-12-27.** Slice 1 of the burl-mount plan.

## Context

A program that opens files cannot read a `.burl`. A folder of the
notebook's notes can be read by any of them. The folder must never change
the notebook, and a file held open must show one version from its open to
its close.

## Decision

**A program and a shard of its own, `burl-mount/`.** Paul, 2026-12-27: *"I
suppose the fuse should be its own flake module and backend can conditionally
depend on it"*. The shard uses the backend's library and the backend never
requires it, so the backend compiles and tests the same with or without it.
It is built on Linux only, and a fault in it cannot take the window down.

**It speaks the FUSE protocol on `/dev/fuse` itself**, not through libfuse3.
Both were tried on a one-file mount and behaved alike. Speaking it directly
adds nothing to the closure, where libfuse3 adds about 11.5 MiB, and needs
no C callbacks or internal Crystal API. The cost is the wire structs, which
`checks.burl-mount-wire` holds to the kernel header. The system's setuid
`fusermount3` mounts either way.

**Each version of a note is its own FUSE node**, with the note's inode
number unchanged, and the kernel keeps what it reads of a node. The obvious
alternative, one node per note with `FOPEN_DIRECT_IO`, was measured: a
private memory map on an older handle read the newer text, `fstat` reported
the newer size, and a shared map failed with `ENODEV`.

**The notebook is read with `Database.read_beside`**, whole, in one
statement, and again when its files change. It never migrates: a notebook
of another format is refused.

**The read log is written when a file is opened**, because the kernel serves
later readers of a version from its cache without asking.

**Every open gets a line, in one of two logs.** A program's first 16 opens in a
minute go to `mount-reads.log`, and the rest, which is what a search does, to
`mount-search-reads.log`, so that a search pushes out only older searches.
Counting the later opens in one line was rejected: after a search by an
assistant the log could not say which notes it read. A full file is renamed
and a new one started, so no line is written twice.

## Consequences

- Linux only. A Mac has no `/dev/fuse` and needs a second front end; the
  names, the snapshot and the log are shared with it.
- The whole notebook's text is held in memory, and reread on each change.
- Saving, creating, renaming and deleting are not built. Their rules are
  decided first.

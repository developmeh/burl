# 0010. One database is one portable file

## Status

Accepted — 2026-08-08. Consequence of
[0009](0009-wasm-embedded-postgres.md); answers the portability question
[0005](0005-embedding-postgres.md) left open.

**Superseded — 2026-08-08 (end of session) by
[0011](0011-sqlite-lean-tail-polyglot.md).** [0009](0009-wasm-embedded-postgres.md),
the ADR this one was a consequence of, was itself superseded the same day
on a structural performance finding — see its Status section. The
one-database-one-file *goal* this ADR argued for is not superseded; 0011
keeps it, by a different mechanism (a SQLite database with a derived ZIP
tail, rather than a tar-of-datadir snapshot). Everything below about *why*
single-file portability matters, and the format's version-lock and
whole-file-save-cost risks, is still the right read of the problem — 0011
just answers it with SQLite's own on-disk stability and WAL instead of a
PGlite datadir dump.

## Context

myBase stored an entire knowledge base — notes, tree structure, and every
attachment, including files over 2 GB — in one `.nyf` file you could copy to
a flash drive and open on another machine. That property is a large part of
what burl exists to reproduce, and every previous storage decision fell short
of it. [ADR-0005](0005-embedding-postgres.md) said so explicitly: "A Postgres
data directory is a directory. If single-file portability turns out to matter
as much as it did for myBase, that argues for revisiting SQLite."

[0009](0009-wasm-embedded-postgres.md) removes that constraint. PGlite's
default filesystem is **in-memory** — the whole data directory lives in the
WASM module's linear memory, with nothing on disk unless something puts it
there. ElectricSQL's own JS distribution exposes this as
[`dumpDataDir()` / `loadDataDir`](https://pglite.dev/docs/api): dump produces
a gzipped tarball of the data directory, and load restores from one. Their
IndexedDB backend is described as ["a layer over the in-memory filesystem,
loading all files for the database into memory on start, and flushing them
after each query if they have changed"](https://pglite.dev/docs/filesystems).

That is precisely the `.nyf` model, arrived at independently.

## Decision

**One burl database is one file.** Opening a `.burl` file loads the entire
Postgres data directory into the WASM instance's memory; saving writes it
back out as a single archive. No data directory, no cluster to administer,
no path for the user to know about.

The file is a **gzipped tar of the PGlite data directory** — the same shape
`dumpDataDir()` produces, so files stay interchangeable with the JS
ecosystem in both directions.

Two things follow that are easy to miss:

**Burl implements this itself; it is not inherited.** `dumpDataDir()` and
`loadDataDir` are JavaScript-layer APIs that walk Emscripten's virtual
filesystem — they are not WASM exports. ADR-0009's own export list
(`pgl_startPGlite`, `PostgresMainLoopOnce`, `pgl_set_rw_cbs`,
`__main_argc_argv`) contains no dump function, and it will not, because
hosting the module from Crystal means Crystal *is* the filesystem. Do not go
looking for an export that does this.

**The ~60 syscall stubs are the file format.** ADR-0009 frames the remaining
work partly as "implement the real syscalls behind the ~60 stubs." Most of
those are file I/O — `open`, `read`, `write`, `stat`, `mkdir`, and friends.
Backing them with an in-memory tree that can be serialised to and from a tar
archive means the VFS implementation and the storage format are one piece of
work, not two. That reframing is the practical reason this ADR exists
separately: it changes what "implement the syscalls" means from drudgery
into the core of the product.

## Consequences

- **Save is explicit and whole-file, not incremental.** Writing a database
  means serialising and compressing the entire data directory. This is
  exactly myBase's model — and exactly myBase's known weakness: reviewers
  reported large databases were slow to open and save. Burl inherits that
  characteristic and should measure it early, at realistic sizes with
  realistic attachments, rather than discovering it at 2 GB. Flush-on-change
  (PGlite's IndexedDB approach) is the obvious mitigation if whole-file
  saves prove too slow.
- **The whole database is resident in memory while open**, attachments
  included. A knowledge base with several gigabytes of embedded files does
  not fit this model on a laptop. Either burl accepts a practical size
  ceiling, or large attachments move outside the archive — which would
  compromise the single-file property for exactly the users who most need
  it. **This is the sharpest open question in the design** and should be
  settled before the attachment UI is built.
- **Crash safety changes character.** With an app-managed server, Postgres's
  WAL protected data continuously. In-memory with explicit save, unsaved
  work is lost on a crash, and Postgres's durability machinery protects only
  what has already been written to the archive. Periodic autosave is not
  optional here; it is the durability story.
- **The format is PGlite-version-locked.** ElectricSQL warn that "the datadir
  dump may not be compatible with other Postgres versions; it is only
  designed for importing back into PGlite." A `pglite.wasm` upgrade that
  bumps the underlying Postgres major version can strand existing files.
  Burl must therefore also support a **plain-SQL export** (`pg_dump`-shaped)
  as the archival and migration format, and should write its own version
  metadata into the archive so a mismatch is detected on open rather than
  discovered as corruption.
- Multi-machine sync becomes "copy a file," with a file's usual conflict
  semantics: last writer wins, no merge. Acceptable for a single-user app,
  and the same deal myBase offered.
- [Design 0001 §7](../design/0001-ui-overview.md)'s `.nyf` import question
  gets a natural shape: read a `.nyf`, write a `.burl`, one file in and one
  file out.

## Progress

### 2026-08-08 — the format exists and round-trips

`pglite-embed/src/burl_file.cr` implements it, and
`checks.pglite-embed-spec` exercises it. Concretely a `.burl` file is:

```
burl.meta                     burl_format / pg_version / pglite_version
data/                         the PGlite data directory, verbatim
data/PG_VERSION
data/global/pg_control
data/base/...
```

Three things settled while writing it that this ADR had left implicit:

- **The metadata member comes first**, so a mismatch is diagnosable with
  `tar tzf` and without burl. It carries the Postgres major version read
  from the datadir's own `PG_VERSION`, which is the check E4 asked for: a
  `pglite.wasm` upgrade that moves the Postgres major version is caught on
  open rather than discovered as corruption.
- **Only the data directory goes in.** The Postgres *installation*
  (`/pglite/{bin,lib,share,icu}`, about 6 MB) is remounted from the pinned
  `pglite.data` on every open, so a file carries the user's data and nothing
  else — an empty database is ~30 KB, not 6 MB.
- **A corrupt file cannot destroy a loaded database.** `load` clears the
  destination only once the archive has proved readable, so a failure part
  way through leaves what was already open untouched. There is a spec for
  exactly that.

It really is an ordinary archive: a spec makes GNU tar list and extract a
`.burl` file and checks the contents, modes and symlinks survive. Nothing
about the format needs burl to read it, which is the point — "one portable
file" is not worth much if only one program can open it.

Not yet settled: E2's save/load performance at realistic sizes (nothing big
enough to measure has existed until now), and E1's autosave.

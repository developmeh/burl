# 0050. Who owns the SQLite connection once there is more than one thread

## Status

**Accepted — 2026-09-25.** Paul ruled **option B**: a second in-process
`Database` handle for save, compact and migration. He also ruled the two
product questions this ADR raised. Edits made during a background save
are **queued** (the plan's D4). At a migration on open, Esc is
**acknowledged only**: it shows that the migration cannot be cancelled,
and the migration carries on, with no abort path (D5). Relayed by the
coordinator, and recorded on burl note 196.

As proposed, 2026-09-25: This is #569's second ADR. It was written by
lane-569 at Paul's request via the coordinator and measured against
master `2a773a15`. **No option below is ruled.** It assumes ADR-0049's
option B: the frame stays in the default context, and blocking work
runs elsewhere. If Paul rules otherwise, this ADR is re-priced, not
reused.

## Context

#569's AC 2: *"A long save, compact or migration on a large notebook
does not freeze the window. The UI shows it is busy and stays responsive
to scrolling and Esc."* Every SQLite call is a blocking C call. Today
all of them run on the frame's thread. Measured at `2a773a15` unless it
says *recalled*:

**What runs on the frame.**
- `App#save_or_compact!` (`ui/src/burl_ui/app.cr:2389-2395`) runs the
  autosave: `@db.compact!` or `@db.save`, inline.
- `#save` (`backend/src/burl/database.cr:650`) prunes, then takes the
  `flock` and rebuilds the lean tail.
- `#compact!` (`:1308`) adds a `VACUUM`.
- Migrations run inside `Database.open` (`:355-368`, `Migrate.run`),
  which `ui/src/ui.cr:547` calls before the first frame.
- `VACUUM INTO` runs at `database.cr:2199` and `import.cr:834`.
- `App` reaches `@db.` or `@database.` at **91** sites across **22**
  `app*.cr` files (`grep -cE '@db\.|@database\.'`, a lower bound, since
  it misses locals).
- `busy_timeout` is **5000 ms** (`database.cr:2816`), applied to every
  connection (`:2702-2703`).
- When the `flock` is contended, Crystal's `flock_exclusive` retries
  with `sleep 0.1.seconds` (stdlib
  `crystal/system/unix/file_descriptor.cr:194-204`). That is a fiber
  sleep, so today it parks the frame's own fiber.

**What assumes one thread.**
1. **`wal_autocheckpoint=0` is per connection and is already set on
   every one.** It is a URI parameter (`database.cr:2701-2703`), and the
   comment at `:2672-2676` says crystal-sqlite3 applies URI parameters
   "on every physical connection it opens". So a second connection does
   not lose it. That holds whichever option is taken. **It must not be
   dropped** (Work guidance; `:2697-2699`).
2. **The `flock` already excludes two handles in one process.** "Two
   `Database` handles must exclude each other exactly when they are on
   the same file, whether they are in two processes ... or in one", and
   `concurrency_spec.cr` leans on the in-process case, because `flock`
   is per open file description and each `#with_exclusive_file` opens
   its own (`:760-766`). **It must not be dropped.**
3. **The on-disk pool is not pinned to one connection.** Only
   `.in_memory` pins it (`:491-492`). For a file, the comment at
   `:571-577` says "the pool never opens a second connection under
   burl's query patterns (queries are sequential and never nested)",
   measured over 2000 simulated frames. It also says what breaks if that
   stops being true: `data_version` compared across two connections, so
   "a UI that reloads every frame". **Two threads sharing one
   `Database` would make checkouts overlap and break that sentence.**
4. **`Merkle#transactional` swaps a field on a shared object.** It sets
   `@db = conn` for the length of the block and restores it in `ensure`
   (`merkle.cr:2054-2065`). Another thread using the same `Merkle` in
   that window writes through somebody else's transaction, or outside
   it. That is a data race on an ivar, and SQLite cannot see it.
5. **The SQLite library is thread-safe in serialized mode.** The pinned
   nixpkgs' `sqlite-3.53.3` CLI reports `THREADSAFE=1` from
   `PRAGMA compile_options` (measured on the CLI of the same
   derivation). crystal-sqlite3 opens with `READWRITE | CREATE` and no
   mutex flag (`ui/lib/sqlite3/src/sqlite3/connection.cr:47`, the local
   vendored copy, pinned in the flake to v0.23.0). So the compile-time
   mode applies (*recalled* SQLite semantics). This makes concurrent use
   *safe* for SQLite. It does not make 3 or 4 correct.
6. **`PRAGMA data_version` sees other connections' commits.**
   `App#detect_external_change!` (`app.cr:3129`) polls it through
   `Database#data_version` (`database.cr:616`). A commit made by a
   second connection *in the same process* reads as an external change,
   exactly as `burl-mcp`'s does (*recalled* SQLite semantics for the
   pragma; the UI's reaction is measured code).

## Options

**A. One owner: the database lives in its own context, and the frame
never runs SQL.**
- *Cost:* all 91+ `@db` sites become requests over a channel. The frame
  draws from a snapshot it holds rather than from queries. That is a
  rewrite of how `App` reads.
- *Buys:* assumptions 1-4 all hold unchanged, because one thread owns
  one connection. It is the cleanest end state.
- *Fails:* until the snapshot exists, a read the frame needs waits
  behind a long save on the owner's queue. **The frame then freezes
  exactly as today**, just one hop away. AC 2 only arrives at the end
  of the rewrite, not partway.

**B. A second handle: the blocking context opens its own `Database` on
the same file for the long operations (save, compact, snapshot,
migration). The frame keeps its own handle for everything else.**
- *Cost:* this is ADR-0015's two-writer configuration inside one
  process. The frame's writes during a background save wait on
  `busy_timeout` (up to 5000 ms). So **the frame must not write while a
  background save holds the write lock.** Its writes are queued in
  memory until the save's result arrives (ADR-0051). Every commit the
  background handle makes shows up as an external change (fact 6) and
  costs one `#reload_from_disk!` (`app.cr:3337`). Its cost on a large
  notebook is not measured.
- *Buys:* assumptions 1 and 2 hold as they already do for burl plus
  `burl-mcp`, and they are tested (`concurrency_spec.cr`). 3 and 4 hold
  because no handle and no `Merkle` is shared across threads. The
  frame's reads stay synchronous and unchanged. The operations AC 2
  names move one at a time.
- *Fails:* a migration at open has no "frame's handle" yet. It runs on
  the background handle with the UI showing a busy frame and nothing
  else open, which is a different code path from save. The in-memory
  database (`Database.in_memory`, pool pinned to 1, `:489-501`) cannot
  have a second handle at all, because a second connection is an empty
  database (`:470-477`). So an in-memory notebook keeps saving
  in-process on the frame, or never saves, which it already does not.

**C. One shared handle behind a lock, used from both threads.**
- *Cost:* the pool must be pinned to 1 (fact 3), and the lock must span
  every `Merkle#transactional` block (fact 4).
- *Buys:* no API change.
- *Fails:* the frame waits on the lock for the length of the save. That
  is today's freeze with a mutex in front of it, so AC 2 is not met. It
  is listed so that it is priced.

## Decision

**Ruled 2026-09-25 (Paul): B, with edits queued during a background
save, and Esc acknowledged only during a migration on open.** The
recommendation below is kept as written.

*Recommended:* **B**, moving `#save`/`#compact!` first and migrations
second. The reason is that it is the configuration burl already runs
and tests between two processes, and it leaves every read on the frame
exactly as it is.

**Paul owes a product answer under B that this ADR cannot price alone:
what a person sees and can do while a background save runs.** Either
edits are accepted and queued, and land after the save, or editing is
held with a visible busy state. That is on-screen behaviour, and the
plan's save slice needs wireframes for it before it is briefed.

## Consequences, if B is taken

- `Database` gains nothing thread-aware. The rule is that **a `Database`
  and its `Merkle` belong to one context for their whole life**. That is
  assertable: record the context at construction, and check it on entry
  to `#save`, `#compact!` and `Merkle#transactional`.
- The Open line "The fiber-safety invariant is wider than its check"
  becomes checkable per handle. `instance.cr:611`'s `vet` and
  `app_serve.cr:218`'s `host.listen` stay in the default context and
  keep today's argument. Neither moves under this ADR.
- `concurrency_spec.cr` gains the in-process, two-*thread* case beside
  its two-handle cases.

## What this does not decide

- Whether burl-mcp's writes ever move off its main fiber. Nothing in
  #569 asks for it.
- A read-only connection for the frame (`query_only`), which would make
  "the frame must not write during a save" enforceable by SQLite rather
  than by `App`. That is worth pricing in the save slice, not here.
- #563's unresolved "malformed" crash. B adds a second long-lived
  connection in the UI process, which is the *connection age* condition
  #563 names as unreplicated. The plan's save slice must run #563's
  arms against it. This ADR claims nothing about #563 either way.

# 0015. An MCP server, and a `.burl` two processes may write

## Status

Accepted — 2026-08-15.

**Amended — 2026-08-22, because the code outgrew one sentence of the
Consequences and an ADR that is wrong about the code is worse than one
that records a revision.** `burl-mcp` gained `burl_database_create`
(commit `5da8d9e`), which writes a new `.burl` at a path the caller
names. The old text said the server "offers no tool to open another",
and read as a promise about *authorship* when the property being
defended was *reach*. The boundary is restated below and the exception
is named, with the conditions that keep it an exception rather than a
crack. Nothing else here changes: there is still no tool that alters
which database the other tools act on, which is the rule that was
actually load-bearing.

## Context

burl is meant to be *used* now, and the thing it was missing is a second
pair of hands: an assistant that can search the tree, read a note, draft
into it, and file what it wrote where it belongs — while its owner is
looking at the same database. The Model Context Protocol is how an
assistant is given tools, so the question is what shape an MCP server
takes in a project built the way this one is.

[0012](0012-single-process-data-library.md) turns out to have answered
half of it already, without knowing the question. It kept a `targets:`
entry in `backend/` producing "a small binary for anything that wants
headless access without the UI — a future import/export CLI, scripting,
tests run from the command line," and it constrained that binary in one
sentence: it "never listens on a socket." MCP's stdio transport fits that
exactly. The **client launches the server as a child process** and speaks
JSON-RPC down its stdin and stdout. There is no port, no socket, no
daemon, and no second lifecycle — the server exists only while a client is
holding its pipes.

So the process model survives. What does not survive is a premise 0012
stated in passing and had no reason to doubt: *"one `.burl` file open at a
time, no multi-client story."* An assistant with write tools is a second
writer, and two of them share a file that is not an ordinary SQLite
database.

Three things break, in ascending order of how badly:

1. **`SQLITE_BUSY` on the first collision.** `.connect` set no
   `busy_timeout`, so a write that meets another writer fails immediately
   rather than waiting the few milliseconds it would take.

2. **[0011](0011-sqlite-lean-tail-polyglot.md)'s save is not atomic with
   respect to another process.** `#save` is: checkpoint the WAL, read
   `page_count`, `truncate` the file to `page_count * page_size`, append a
   fresh ZIP tail. The truncate and the append are raw file operations on
   bytes SQLite has no lock on and no opinion about. SQLite's *automatic*
   checkpointer fires on its own in any connection once the WAL passes a
   page threshold — so a second process checkpointing between our
   `page_count` read and our `truncate` pushes pages past the size we just
   measured, and the truncate cuts committed data off the end of the
   database. `VACUUM` (from [0014](0014-reclaiming-space-with-a-measured-vacuum.md)'s
   `#compact!`) rewrites the whole file and lands the same way.

3. **The running UI would keep drawing, and then overwrite, a stale
   view.** `TreeView` materialises immutable `Note` structs and the body
   pane's editor is loaded once per selection change. `#flush_body!` would
   write that in-memory buffer straight over an assistant's edit to the
   same note.

The first is a nuisance; the second eats databases; the third quietly
loses work.

## Decision

**A `.burl` may be open for writing by more than one process, and burl
takes the three mechanisms that requires.**

### The server

`burl-mcp` (`backend/src/mcp.cr`, `backend/src/burl/mcp/`) is a second
consumer of the data library, hand-written against stdlib `JSON` and
nothing else. `Protocol` owns the JSON-RPC envelope and the handshake and
knows nothing about notes; `Tools` owns the tool table over `Burl::Notes`
and never touches a pipe; `Server` is the only thing that reads stdin.

No shard, deliberately. The three Crystal MCP shards that exist are dead
or partial — the most-starred has 11 stars, 8 commits, nothing since July
2025 and no release; one is serialization types with no transport; one was
created and abandoned the same day. The alternative to hand-writing is a
Node or Python server reimplementing or shelling out to the data
library — a runtime dependency across a process boundary, the one
dependency shape this project has never taken and the stated reason PDF
export is a non-goal. What is left is small, and it takes **zero shards**,
so it is also the only part of `backend/` that never meets the `cmark`
postinstall problem.

Two protocol choices are decisions rather than details:

- **The legacy `2025-06-18` revision.** The current one (`2026-07-28`) is
  a breaking redesign — no handshake, per-request version metadata, a
  mandatory `server/discover` — and buys a tools-only server nothing.
  Clients in the field are dual-era. Revisit when a client burl cares
  about drops legacy support.
- **Declare `{"tools":{}}` and nothing else.** Clients gate
  `resources/list`/`prompts/list` on the declaration and never send them;
  declaring a capability with no implementation behind it produces a
  specific "advertises X but does not implement it" diagnostic.

The tool surface is full parity with `Burl::Notes`, delete and move
included. `burl_note_delete` cascades and **returns every deleted row**,
so `burl_note_restore` can put them back — the same capture-then-restore
shape `EditController#delete_selected` uses, exposed rather than
reimplemented, because there is no undo stack on this side of the app.

### Two writers, one file

Three changes in `Burl::Database`, and they stand or fall together:

- **`busy_timeout=5000`** on `.connect`.
- **`wal_autocheckpoint=0`** on `.connect`. This makes `#save` the only
  thing in either process that ever checkpoints, which is what the lock
  below can then serialise. The WAL simply grows until the next save;
  both writers save often enough to bound it (burl on its 5s tail
  debounce, `burl-mcp` after every mutating tool call).
- **A cross-process `flock` on the `.burl` itself**, spanning
  checkpoint-through-append in `#save` and vacuum-through-append in
  `#compact!`. `flock` because the dangerous steps are the ones SQLite
  cannot see; on Linux it is a mechanism entirely separate from the
  `fcntl` record locks SQLite uses, so taking it cannot interfere with
  SQLite's own locking. The `.burl` itself rather than a sidecar
  `<path>.lock`, because a second file next to the database would be
  against [0010](0010-single-portable-file.md)'s whole premise.

`burl-mcp` calls `#save` after every mutating tool call — ~3.6 ms on a
realistic 500-note/40 MB database, nothing beside a tool round trip — so
the moment a tool returns, the file on disk is a complete self-contained
polyglot whether or not burl is running to save it.

### The UI notices

`App` asks `PRAGMA data_version` once a frame, beside the `stat` and
`COUNT(*)` already there. The pragma's asymmetry is the whole mechanism:
it moves when **another connection** commits and stays put for the
connection's own writes, so the app distinguishes "somebody else wrote"
from "I wrote" without tracking its own writes at all — the version that
would need every mutation site to remember to re-baseline, which is the
"one call site nobody remembered" shape of bug this codebase keeps
finding by hand.

On a change, `App#reload_from_disk!` compares a fresh read against what
the tree is showing and, if they differ, adopts it *in place*: same file,
same selection (restored by id, because `replace_items` clamps by index),
same expansion state, same mode. Two rules govern the body pane:

- **The user's in-progress typing outranks the other writer** and is
  flushed first, guarded on `@body_autosaver.dirty?`.
- **The editor is not rebuilt while the caret is in it.** In `EditBody`
  the buffer is the newer of the two by definition; replacing it would
  throw away the caret and scroll position mid-keystroke. Everywhere else
  the pane is read-only, and "a read-only view cannot have diverged from
  the database" — the invariant `#sync_body_to_selection!` documents — is
  exactly what stops being true once a second writer exists.

**The undo history is cleared** when a reload adopts something.
`EditController`'s `Edit` closures capture whole `Note` structs and replay
through `Notes#restore`, which reinserts *by explicit id* — so an undo
taken after somebody else edited those rows does not fail loudly, it
silently writes the captured body back over their work. Losing the history
is a real cost and still the cheap side of that trade.

The footer says so, in the file zone (which is already the transient
status line for things happening *to* the database) rather than as a
fourth mode chip (which answers "where is the keyboard", a different
question).

## Consequences

- **`wal_autocheckpoint=0` is load-bearing and invisible.** With one
  writer, putting it back changes nothing observable — which is exactly
  why a future edit could drop it as dead weight and re-arm a
  database-eating race that only fires when two writers meet.
  `backend/spec/concurrency_spec.cr` asserts the pragma's value directly
  for that reason, and it is the first thing to check if a `.burl` is ever
  found truncated.
- **A `.burl` now carries a `-wal` sidecar for longer than it used to.**
  It is emptied by every `#save`, so the single-portable-file promise
  holds at every point a user could copy the file — but a crash between
  saves leaves more in the WAL than before. That is WAL working as
  intended, not a regression.
- **Undo becomes losable by someone else's action.** Documented above,
  visible in the footer, and the honest price of concurrent editing.
- **The tool surface is a security boundary now, and the boundary is
  _reach_, not authorship** (amended 2026-08-22). `burl-mcp` takes one
  database path in argv, and **no tool changes which database the other
  tools act on**. That is the rule. The client's config — not any tool
  call — remains where a person decides which `.burl` an assistant can
  reach.

  This used to be written as "offers no tool to open another", which
  was true and is no longer, because `burl_database_create` writes a new
  `.burl` at a path the caller names. Creating is not opening, and three
  properties are what keep that a distinction rather than a dodge: the
  new `Database` is **closed before the tool returns**, so no handle to
  it survives the call; every other tool still acts on the served
  database, asserted by a spec rather than only stated here; and the
  result carries a `serving` field naming the database that is actually
  being served, because a model that has just made a database has every
  reason to try writing into it next.

  What the tool does widen is disclosure, and that is worth stating
  rather than discovering: "already exists" versus "no directory at"
  tells a caller something about the host's filesystem. That is the same
  class of answer `burl_attachment_add` already gives for a path it
  cannot read, and it is bounded by the tool refusing to create parent
  directories — it will not manufacture structure on the host. It does
  **not** compose with `burl_attachment_add` into an arbitrary-file
  write: the bytes it lays down are a fresh burl-format file that no
  argument controls, only the filename, and only where nothing exists.
- **0012's process model is unchanged and its multi-client premise is
  not.** There is still no service, no wire protocol between backend and
  UI, and no daemon. What changed is that "one `.burl` open at a time" is
  no longer assumed anywhere. 0012's own trigger for reintroducing a
  service boundary — "if burl ever grows a second UI" — is untouched: a
  stdio child process is not a second UI.
- **`Database#data_version` reads off the pooled handle** rather than a
  pinned connection, on the measured basis that burl's queries are
  sequential and never nested (2000 simulated frames, one distinct value
  throughout). If that ever stops being true the symptom is a UI that
  reloads every frame, and `.in_memory`'s pinning is the fix.

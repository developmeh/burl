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

**Amended — 2026-09-12, because the shape of a write's answer was a
decision this document never recorded, and #511 changed it.** Four
tools — `burl_note_create`, `burl_note_set_body`, `burl_note_append`,
and `burl_note_set_line`, which #511 added to replace one line by the
id a read gave it — used to answer with the whole note and then a
`blocks` array spelling that same body a second time, one
`{stable_id, text}` per line. They now answer with the note's identity,
its hash, its queued write-conflict count and the merge verdict, and
with neither its text nor its blocks.

**Four, not every write, and the population is worth stating rather
than quantifying over.** `burl_note_rename`, `burl_note_move` and
`burl_note_set_format` were already bodyless and are untouched; they
carry no `hash`, so a rename does not hand a caller the `base` for a
following body write. Of the tools that answer with one live note,
`burl_note_read` is now the only one returning text or blocks — but
`burl_note_delete` still answers with a body for every note of the
subtree it took, and a `blocks` array beside them, deliberately and
unchanged: that payload is the only undo on this side and
`burl_note_restore` reads it back field by field. It is the largest
answer this server can produce and #511 does not touch it.

**This is a breaking change to a published tool contract** — a client
that read `body` off one of those four gets a missing key rather than a
smaller answer — which is why it is recorded here rather than only in a
commit message. The transport rule is untouched: each of these is still
one compact JSON object on one line.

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

**Amended by [ADR-0065](0065-burl-mcp-delete-moves-a-note-into-deleted-and-only-a-person-deletes-for-good.md)
(2026-12-02):** `burl_note_delete` now moves the note into the Deleted
section and answers `restore: {"id": ...}`, without bodies; the payload
described here is what an older server answers, and `burl_note_restore`
still takes it.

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
- **Four write tools answer with what happened to the note, not with
  the note** (#511, amended 2026-09-12). `burl_note_create`,
  `burl_note_set_body`, `burl_note_append` and `burl_note_set_line` were
  each built by the same method that built a read, so their answers were
  a read's worth of bytes on top of arguments that had just carried the
  text — the body once as `body`, and again across `blocks` with a
  32-character id on every line. The other mutating tools are untouched:
  three were already bodyless, the task tools have their own shape, and
  `burl_note_delete`'s payload is an undo and stays whole.

  **The failure this fixes is not slowness, and measuring it is what
  showed that.** Driven against a copy of a large `.burl`, every one of
  these writes finishes server-side in well under a tenth of a second
  and nothing waits on anything; the file's own `flock` and save are a
  small fraction of that, and the merge costs under ten milliseconds
  over an unconditional overwrite. The bytes were never the database's.
  What the bytes do is defeat the client: a result past a client's
  per-result ceiling is **refused**, and a refused result is not a
  smaller answer, it is no answer. So on the notes where this mattered
  most, a write that had already succeeded and been made durable came
  back carrying nothing the caller could read — not the body, not
  `merge`, not `write_conflicts`. Measured on a 1,000-line note on
  2026-09-12: a read is about 122 KB, and each of the three writes now
  answers in under 700 bytes.

  **What a caller gives up is the merged text, not the knowledge that a
  merge happened.** On a write that diverged, the returned body used to
  be the answer where the caller's own text was not. That text is now
  one `burl_note_read` away and `merge.diverged` is what says to go and
  get it. The signal is untouched, and it was never the body's to
  carry: `mcp_spec.cr`'s merge example asserted the returned body under
  a comment claiming that without it a merged write and a clean one
  were indistinguishable, and asserted `merge.diverged` three lines
  below — so the property the comment reserved to the body was being
  checked beside it, in the same example, the whole time.

  `hash` stays in the answer deliberately. A caller that writes twice
  in a row still has the `base` for its second write without reading in
  between; removing it would have bought bytes and charged a round
  trip.

- **`burl_note_set_line` moves one line, and exists for the caller's
  side of the wire** (#511). `burl_note_set_body` could already change
  one line through `lines`, at the price of sending every other line
  back to do it — so the safer of its two forms was also the larger,
  and the tool surface was teaching the more expensive habit. The new
  tool takes `{id, stable_id, text}` and one of `base` or `force`.

  It deliberately does **not** save the server any work: it reads the
  note's blocks, substitutes one, and hands the whole array to the same
  three-way merge `burl_note_set_body` uses, with the same
  `Side::Theirs` rule and the same refusals. That reconstitution is
  cheap and measured; the expensive part was a caller emitting a note
  to change a line of it.

  Every id passes through unchanged, which is the property to preserve
  if this is ever rewritten: a line the edit does not name has to reach
  the merge **as itself**. Dropping those ids does not merely re-mint
  the note — it resurrects the old text beside the new, because the
  merge reads an unnamed line as an insert and the base's line as still
  wanted. A spec asserts the ids across an edit, and a second asserts
  the merged body, precisely so that the failure is caught as
  duplication rather than as a subtle identity change nobody can see in
  the text.
- **`burl_note_insert_lines` and `burl_note_replace_lines` change how
  many lines a note has, the same way** (plan 409, amended 2026-10-14).
  Insert takes an `after` line id (none for the top) and the new lines;
  replace takes a `from` and `to` id, inclusive, and zero or more lines.
  Both spell the rest of the note from the blocks the caller read, hand
  it to the same merge, and answer as `burl_note_set_line` does, so the
  four write tools above that answer with what happened are now six.
  Two choices in them are not the merge's:

  - **Insert refuses an anchor that is no longer in the note**, checked
    against the note as it is, not the base. The merge adopts a foreign
    deletion of an untouched line, and the new lines, carrying no id,
    would otherwise land where the anchor used to be, which is a place
    the caller never chose. The check is the write transaction's own
    (`require_line` on `Notes#merge_body_lines` and `#set_body_lines`,
    read inside their `BEGIN IMMEDIATE` window): it was first a read
    ahead of that transaction, and a deletion landing between the two
    produced exactly the placement it refuses. Inserting
    into an empty note replaces its one empty line rather than leaving it
    under the new ones.
  - **Replace writes its lines as new lines and does not name the
    run's.** To the merge that is a deletion and an insertion, so a
    line in the run that somebody else edited since the read outlives
    the replacement, after it, in run order (deletion loses to edit).
    Reusing the run's ids for the first replacements would instead have
    Diff3'd a stranger's edit into text written to replace it. **Any**
    edit counts, a whitespace-only one included, so a line that only
    gained trailing blanks survives a replace that meant to delete it.
    That reads as noise to a person, and it is kept on purpose: an edit
    beats a deletion everywhere in the merge, with no special case here
    (coordinator ruling, 2026-10-14).
- **Finding the line comes before writing it** (plan 409 slice 3, Paul,
  2026-10-14). `burl_note_grep` returns a note's matching lines with
  `context` lines either side and their ids, in grep's hunks, so an agent
  confirms the spot and inserts after it without reading the note; it
  answers with the note's `hash`, so that insert merges against `base`.
  Four choices in it:

  - **The pattern is plain text unless `regex: true`.** The commonest
    search on a todo.txt note is a project, `+burl`, and as a regex that
    does not compile. A regex that does not compile is refused with the
    compiler's reason, never matched as text.
    `case` is `burl_search`'s string with its default (insensitive for
    text, sensitive for a regex), and both fold case the regex engine's
    way, so final sigma folds the same either way (burl-ff measured them
    disagreeing when plain text used `downcase`).
  - **A grep has a cost budget, 2 s of matching across all its lines**
    (burl-ff measured, burl-fb ruled). PCRE2's match limit bounds one
    line, and 500 lines just under it held the server for 36 s with no
    error. Past the budget, or on a line that hits the engine's limit,
    the grep is refused as too expensive, never answered in part.
  - **A page may end inside a hunk, but only just before one of its
    matches.** Whole hunks per page was the first version: every line
    matching with context 1 made one hunk of the whole note, a single
    page past any ceiling. Resuming starts at the next match, whose
    leading context the page before already sent.
  - **No match is an empty list, not an error**, and `next` is always
    present, `burl_note_read`'s rule.

  In a markdown note a section can be named by its heading instead:
  `section` on `burl_note_read` returns one heading's lines, and `under`
  on `burl_note_insert_lines` adds to the end of one, after its last
  line that is not blank so the separating blank stays before the next
  heading. Headings are the parser's (`MarkdownHeadings`), so a `#`
  comment in a fence is never one; a heading is named by its text, by
  its `#`s and text, or by its line's id, and a missing or ambiguous one
  is refused with the candidates and their ids, nothing written. `under`
  finds its anchor in the blocks the write is made against and then
  requires that line exactly as `after` is required.
- **What #511's A and B do not fix, stated because the amendment above
  otherwise reads as though the large-note failure is closed.** It is
  not. The byte figures quoted here are of the tool's JSON string, and
  that is not what a client's ceiling counts. On the wire the string sits
  escaped inside `content[0].text`, and the ceiling is tokens over the
  unwrapped text, where a 32-character hex id tokenises at nearer two
  characters per token than the four a bytes-over-four estimate assumes.
  So the usual estimate **understates** a read, by roughly twofold across
  the `blocks` half of it.

  The direction is safe for every claim made above — a write's answer is
  at most the bytes measured, and these writes got smaller by more than
  any tokenisation factor — but it means a *read* is further past a
  client's ceiling than the numbers suggest. Shrinking writes does not
  move that. So #511's first acceptance criterion, a fresh session
  reading its two largest notes with default arguments and no refusal,
  is **not advanced by this change**, and the new instruction to read a
  note again when `merge.diverged` is true routes a caller back to the
  tool that is refused on exactly those notes. That is what a read
  projection and a paged read are for, and neither is here.

- **One real client is known, named, and survives** (#511). "Clients
  cannot be enumerated" is true of a client nobody here knows about and
  false of the one checked into this repository:
  `hermes-memory-plugin/__init__.py` drives this server. It reads `id`
  off a create and nothing else, takes a body only through
  `burl_note_read`, and reaches every field with `.get()` rather than
  indexing — so a key that stopped being there would not even raise in
  it. It needs no change for this amendment.

  Naming it is worth more than the disclaimer it replaces. A reader
  asking "what broke" can check one file rather than weigh a general
  warning, and the next person changing this surface has a concrete
  first caller to run rather than an abstraction to worry about. The
  honest residue is small and stays: a client neither this repository
  nor its authors know about cannot be checked, and this is a breaking
  change for one that read `body` off a write.

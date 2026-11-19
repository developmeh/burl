# 0016. Sync: content-addressed blocks and stable ids, not operational transformation

## Status

Accepted — 2026-08-15.

**Nothing here is implemented.** This records a decision taken before any
code, because its first step writes identifiers into durable user prose and
is expensive to undo afterwards. Tickets
[#38](https://todo.sr.ht/~ninjapanzer/burl/38)–[#49](https://todo.sr.ht/~ninjapanzer/burl/49)
track the work, and
[#48](https://todo.sr.ht/~ninjapanzer/burl/48) — a stable identity — is the
one that must land first.

Revised the same day it was accepted, before implementation: the first
draft tracked changes with per-device counters, per-peer watermarks and a
tombstone table, and kept `body` authoritative with blocks derived. Both
were replaced — see *Two mechanisms this replaced* below. The reasoning
that produced them is kept there rather than deleted, because it is what
the current decision was chosen against.

## Context

burl should be usable on more than one machine, and eventually on Android.
The model wanted is **the Palm Pilot's, not Dropbox's**: devices each fully
usable offline, meeting on the local network to reconcile, with a diff pass
honest about what it cannot merge. Cloud storage (Box, Google Drive) and
`rsync` are then *transports* for that reconciliation rather than
substitutes for it — which also answers Android, where a sync service of
burl's own would be exactly the recurring cost this project should not take
on while Drive and Box are already installed and already paid for.

### Whole-file sync cannot work, and the reason is [0011](0011-sqlite-lean-tail-polyglot.md)'s save

`#save` is: checkpoint the WAL, read `page_count`, truncate to
`page_count * page_size`, append a fresh ZIP tail. A sync daemon uploading
between the truncate and the append ships a torn file — valid-looking
SQLite with no tail, or a stale tail glued to new pages. The `flock` and
`wal_autocheckpoint=0` that [0015](0015-mcp-server-and-two-writer-burl.md)
added protect two *local* writers; a sync client holds neither, knows
nothing about the WAL, and may swap the inode under an open handle. And
every such service resolves a conflict by writing a second file, which for
a database is data loss with extra steps.

### The schema decides more of this than the topology does

Read against `backend/db/schema.sql`, not assumed:

- **`notes.id` is a local rowid** (`INTEGER PRIMARY KEY`). Two devices
  offline both create a note and both get the same id.
- **There are no tombstones.** Every foreign key is `ON DELETE CASCADE`,
  so "deleted here" and "never existed here" are the same state on the
  wire. `burl_note_delete`'s captured subtree
  ([#28](https://todo.sr.ht/~ninjapanzer/burl/28)) is in the *response*,
  not the database — an undo, not a tombstone.
- **`updated_at` is wall clock.** The `notes_set_updated_at` trigger
  maintaining it is a head start, but `strftime` across skewed machines
  makes last-writer-wins pick the wrong writer.
- **Sibling order cannot converge.** `sort_key` is a REAL midpoint —
  two devices computing `(before + after) / 2` for the same slot get
  different reals forever. schema.sql already flags the related renumber
  problem as arriving sooner under REAL than it would have under Postgres
  numeric.
- **`rich_spans` are character offsets into `body`**, so any merge finer
  than whole-note replacement must remap them or silently corrupt styling.
- **`body` is one opaque `TEXT` column**, which is why change tracking
  could only ever be whole-note, and why almost every hard problem in this
  design reduces to "character offsets into a mutable string".

Three things the schema gives away free: `notes_fts` is external-content
FTS5 and `links` is derived from body text, so **neither crosses the
wire**. And `files` is content-hash addressed, chunked and deduped —
an idiom already in the codebase that most of this decision generalises.

### Operational transformation is the wrong tool for this topology

Google Docs does not run peer-to-peer OT. It uses the **Jupiter** model: a
server serialises every operation into one authoritative linear history and
each client transforms only against that, which is what keeps the
transformation functions tractable — a client needs only TP1. Decentralised
OT among three or more peers additionally needs **TP2**, which is hard
enough that several published algorithms were later shown to violate it and
diverge. burl is serverless by construction here, with divergence measured
in days rather than the seconds between two Docs clients.

Worth separating three words that get used interchangeably: **addressing**
(what a change refers to), **representation** (how an edit is recorded —
"event sourcing" names storing the log as truth, and only this), and
**convergence** (how concurrent edits merge — OT, CRDTs, or refusing to
merge). What is wanted from OT is its merge *semantics*, not its liveness;
real-time collaboration is not a goal.

## Decision

Eight parts. The ordering is load-bearing — parts 1 and 2 write identifiers
into user-visible files, so they cannot be revised cheaply later.

### 1. A stable identity, before anything is written into text

Notes and blocks get an identity that is not the rowid — a UUID, or a
device-scoped id. This lands first because parts 2 and 5 embed it in body
text and in hashed content, and embedding a rowid would put wrong
identifiers inside durable user prose the moment two devices meet.

Add it as a **column**, leaving rowids local. That keeps `sqlar.name`
(`notes/<id>/<filename>`, under a CHECK constraint) working untouched,
which an id-remapping scheme would have forced a rewrite of.

### 2. Links carry the id: `[[Text::id]]`

Both halves. The id is authoritative, so a link survives a rename; the text
is presentation, so the raw file still reads like prose.

Storing **both** is required by [0011](0011-sqlite-lean-tail-polyglot.md)'s
recovery ladder: a bare `[[::uuid]]` would leave stock `sqlite3` and any
text export showing meaningless identifiers. This also closes a gap
`Notes#rename` documents as deliberate — it is "notably *not* a rewrite of
anyone's body text", so renaming currently leaves every inbound
`[[Old Title]]` dangling.

Ids are **bound on resolve**, reusing the trigger that already exists:
`resync_referrers!` fires from `#create`/`#rename`/`#restore` because
people "mention it, then make it". It gains one action — write the id into
the referring content. That rewrite adds only the invisible half and never
changes a visible character, which is why it does not break rename's
promise; the code should say so, or the next reader will read the rule as
abandoned.

**Binding stays local.** Each device resolves the same title to the same
stable id independently and converges without exchanging the rewrite.
Refreshing a stale text half is likewise cosmetic — a link whose text no
longer matches its target still works — so it can be lazy or batched.

### 3. Blocks are the truth; `body` is materialised from them

A note's content is rows in a `blocks` table, each with a stable id, an
ordinal, and its text. `notes.body` becomes a **trigger-maintained
concatenation** of them.

That materialisation is what makes this affordable, and it is why the
earlier "keep `body` authoritative, derive blocks" position was abandoned.
With `body` still present and correct:

- stock `sqlite3` and the [0011](0011-sqlite-lean-tail-polyglot.md)
  recovery ladder see whole documents, exactly as now;
- `notes_fts` keeps working unchanged — it is external-content over
  `notes(title, body)`, and the existing `notes_fts_au` trigger fires on
  the materialising update;
- every exporter (`html_export.cr`, `sql_export.cr`, Markdown) is
  untouched.

What it buys is the removal of the design's single worst fragility.
Deriving blocks from a text buffer means *matching* them across two
versions heuristically, and identity fails exactly when a large edit makes
it matter most. As rows, identity is real. Three further consequences fall
out: `rich_spans` become block-local and short-lived, so `RichText.shift`
stops being a whole-buffer concern; merge granularity is native rather than
inferred; and [#33](https://todo.sr.ht/~ninjapanzer/burl/33)/[#34](https://todo.sr.ht/~ninjapanzer/burl/34)'s
whole-buffer re-parse per frame becomes per-dirty-block.

**The cost is the editor, and it is real.** The body pane edits a flat
buffer with substantial invested machinery — wrapping, find, undo,
rich-text runs. Blocks as truth means per-block editing
([#46](https://todo.sr.ht/~ninjapanzer/burl/46)), the Logseq/Notion model.
Re-splitting a flat buffer on flush instead would reintroduce the very
heuristic this part exists to delete, so it is not a fallback.

*Note, 2026-11-19 (plan 280 BODYIDSHIFT):* `Notes#merge_body` pairs a whole
body's lines with the base's ids by index, which is right only for a body
with the base's line count. A caller that adds or removes a line passes ids
through `Notes#merge_body_lines`, and `merge_body` refuses any other length.

One hazard to design around: `notes_set_updated_at`'s comment reasons about
a trigger that "only re-enters itself (not another table's trigger)". A
`blocks` → `notes` trigger breaks that premise. Recursion depth and the
`UPDATE OF` column lists need re-checking, not assuming.

### 4. Sibling order: a fractional index with a device tiebreaker

Replace the bare REAL midpoint with a fractional index carrying a device
tiebreaker, so two devices inserting into the same slot produce different
but *deterministically ordered* keys. This deletes an entire conflict class
outright and fixes the renumber-pass problem schema.sql already flags. It
is small, self-contained, and worth doing ahead of everything else.

### 5. A content-addressed object store and a Merkle tree

Change tracking is content hashes, not bookkeeping. A block hashes its
content; a note hashes its identity, title, format, block hashes and its
children's hashes; the tree has a root hash. Sync compares roots and
descends only where they differ, so cost is proportional to what changed
rather than to database size. Each peer's sync state is **one root hash**.

This one mechanism supplies change detection, the fork point, the
three-way merge base, and history. It also generalises `files`, which is
already content-hash addressed, chunked and deduped.

The safety argument is the point. Per-device counters fail *silently* when
a write path forgets to bump one, and that invariant is spread across every
mutation site. A hash is derived from content, so the invariant lives in
one place — the save path. That is a categorically smaller risk surface
than a diffuse one, and it is the same class of invisible load-bearing
invariant [0015](0015-mcp-server-and-two-writer-burl.md) was bitten by with
`wal_autocheckpoint=0`; it deserves the same treatment, a spec that fails
when it is dropped.

Costs: hashing on save is O(depth) up the path from the changed note; the
object store accumulates and needs GC, which must be reconciled with
[0014](0014-reclaiming-space-with-a-measured-vacuum.md)'s `#compact!`.

> **Built, 2026-08-15 (ticket #45).** The serialisation, the tables, where
> GC lives and what all of it measured are in the
> [addendum](#addendum-2026-08-15-the-serialisation-the-store-and-where-gc-lives)
> below. It is not optional reading: the exact bytes a note hashes to are
> a wire format in everything but name, and the next person to touch them
> must not have to guess.

#### Two mechanisms this replaced

- **Per-device counters and per-peer watermarks.** Superseded by root
  hashes, for the diffuse-invariant reason above.
- **A tombstone table.** With a fork-point tree, "present in base, absent
  in mine" *is* a delete, and "absent in base, present in theirs" is a
  create — the distinction tombstones existed to make comes free from
  having a common ancestor. This is git's model, and it removes a table
  and its discipline entirely.

### 6. Convergence: three-way merge over blocks, resolver for the rest

No OT. No CRDT yet.

The merge base is the fork-point tree from part 5, so the content-addressed
store doubles as the base store. Resolution in three tiers: different
blocks in one note are **not a conflict at all**, which is most of what
note-level sync would have flagged; same block, non-overlapping regions
auto-merge by diff3 (todo.txt is the happy case, being line-structured by
design); genuinely overlapping edits go to a resolver offering
base/mine/theirs, with **keep-both as the default** since it never loses
text.

**A conflict must never block the sync.** Mark the block, store both
versions, finish everything else, resolve later. Git stops the world on
conflict; that is right for code and wrong for notes syncing off a phone.

Two carve-outs: if either side has `rich_spans` on a conflicting block,
skip auto-merge and send it to the resolver; and tree conflicts are a
*different* resolver, where the default is that **deletion loses to edit**
— resurrecting a subtree is recoverable and the alternative is not. Titles
resolve before the link graph is rebuilt, since a title change moves which
`[[links]]` bind.

A text CRDT stays the right long-term tool if fine-grained merge ever
justifies itself, and blocks make adopting one *cheaper* later — it slots
in per block, seeded from that block's text, with bounded metadata. It is
not first because its state is an opaque blob that fights the recovery
ladder, and because no mature Crystal implementation exists.

### 7. Transport: LAN peers first, cloud as a carrier

Peer-to-peer over the local network is the first-class path. Cloud storage
carries **change sets through a shared folder** — closer to a mailbox than
a filesystem — for peers that never meet on a LAN, which is the Android
case. Whole-file copying is not a sync mechanism.

Independent of all of it, and worth doing first: **make `#save` atomic to
an outside observer** (write-and-rename, or a tail-first ordering). That
alone makes plain `rsync` and a Drive folder dramatically less dangerous.

> **Corrected by [0017](0017-atomic-publication-not-an-atomic-save.md)**
> (2026-08-15, ticket #50), which set out to build exactly that and found
> the premise wrong twice over. Neither named ordering works: a ZIP is
> located by scanning *backward* from the end, so every save has to
> rewrite the last bytes and no ordering leaves every intermediate state
> readable. And write-and-rename swaps the inode under a live SQLite
> handle whose `-wal`/`-shm` are named from the path, leaving the writer
> on an unlinked inode and the next opener recovering a WAL for a
> database that is gone.
>
> The deeper error is "atomic `#save`" itself. An observer copying tens
> of megabytes issues thousands of reads, so a file that changes
> *between* them yields a torn copy assembled entirely from untorn
> writes. What a whole-file reader needs is not an atomic write but a
> file that stops changing — a fresh inode. That is
> `Database#publish_copy_to`, and a sync transport is pointed at a
> published path, never at the live `.burl`.

SQLite's **session extension** is available in the linked library —
`nixpkgs#sqlite` 3.53.3 reports `ENABLE_SESSION` and
`ENABLE_PREUPDATE_HOOK`, and `backend/flake-module.nix` links `pkgs.sqlite`
— but `crystal-sqlite3` binds none of it. It is row-granular, so it cannot
serve block-level text merge, but changeset inversion is a real undo, which
burl otherwise lacks outside MCP's delete/restore payload. Spiked
separately ([#47](https://todo.sr.ht/~ninjapanzer/burl/47)) rather than
committed to here.

### 8. Presentation

The id is in the file and never on screen. The editor and rendered view
both hide it; **colour distinguishes bound from unbound**, extending the
predicate behind `@dangling_links` and the two kinds of blue `app_body.cr`
already draws. During migration a third state exists — resolves by title
but not yet bound — and is folded in with linked, because it behaves as
linked and the user cannot act on the difference.

Hiding a run means on-screen text differs from buffer text, so **links
become atomic tokens in the editor**: the caret never enters one, arrows
step over it, Backspace deletes it whole. That bounds the display/buffer
mapping to whole-token skips.

That is bounded work, and worth sizing rather than fearing: thirteen call
sites consume body offsets, of which about eight matter (two hit-tests, six
`body_offset_of`, two caret; one is `demo_seed.cr`). The body pane already
tokenises and extracts links **per line**, and `WikiLinks` refuses to let a
link span a newline, so a hidden run always sits inside a token the code has
already found. The risk is off-by-one subtlety, not volume — and part 3
shrinks the buffer each mapping spans from a note to a block.

Because nobody hand-types an identifier, **the `[[` autocomplete dropdown
is a prerequisite, not polish** — it is the only practical way to author a
correct link, and create-on-miss binds an id at the moment of typing.

### What can ship alone

Parts 1, 2, 4 and 8 — stable identity, `[[Text::id]]`, fractional
ordering, the picker and the hidden id — **deliver value with no sync
engine at all**: links that survive renames, an authoring affordance the
feature currently lacks, and permanent resolution of duplicate-title
ambiguity. Part 3 adds block-level backlinks, todo.txt line identity
(unblocking [#25](https://todo.sr.ht/~ninjapanzer/burl/25)–[#27](https://todo.sr.ht/~ninjapanzer/burl/27)),
and a plausible answer to #33/#34 — still with nothing syncing.

Parts 5–7 are where the remaining cost lives, and they can wait
indefinitely without stranding any of it.

## Addendum, 2026-08-15: the serialisation, the store, and where GC lives

Part 5 shipped ([#45](https://todo.sr.ht/~ninjapanzer/burl/45),
`backend/src/burl/merkle.cr`). This records the answers it had to pick,
because two of them are effectively a wire format and one of them is a
decision about *where* work happens that is invisible in the code.

Blocks (part 3) do not exist yet, so a note hashes its own fields rather
than its blocks' hashes. When blocks land, the note object gains a block
list and the version tag below moves; nothing else about this changes.

### The bytes a note hashes to

Netstrings — `<byte length>:<bytes>,` — in a fixed field order, behind a
format tag:

    12:burl-note-v1,
    <stable_id>
    <parent's stable_id, optional>
    <sort_key> <title> <format> <body>
    <rich_spans, optional>
    <child count> <child hash>...

where every angled field is a netstring, an optional field is `-` for NULL
or `+` followed by a netstring, and children are hashes in `sort_key`
order. The forest root is the same shape under `12:burl-tree-v1,` with
only a count and its children — burl's notes are a forest, so the root is
synthetic rather than any one note. The hash is SHA-256 of those bytes,
rendered as 64 lowercase hex characters, and the store holds the bytes
under that hash, so `hash == sha256(body)` is checkable and is checked.

**Included**: `stable_id`, the parent's `stable_id`, `sort_key`, `title`,
`format`, `body`, `rich_spans`, and the children's hashes.

**Excluded, deliberately**: every rowid — a rowid is assigned per
database, so hashing one would make identical notes hash differently on
every machine and report everything as changed, always — and `created_at`
and `updated_at`, because a wall-clock timestamp in the hash makes two
devices diverge over nothing.

**Also excluded, and this one is a gap rather than a decision**: `icon`,
and attachments (`sqlar`, `note_files`). They are outside the field list
this was specified against, and the consequence is that changing a note's
icon or its attachments does not move any hash and will not, on its own,
travel. Naming it here rather than leaving it to be discovered.

#### Why it is injective

Two different notes must not be able to produce the same byte string, and
the classic way to fail that is field-boundary confusion: with plain
concatenation, `title = "ab", body = "c"` and `title = "a", body = "bc"`
are the same bytes. Every variable-length field here is preceded by its
exact byte length in ASCII decimal, so a reader consumes digits to `:`,
takes exactly that many bytes, and expects `,` — there is no lookahead and
no ambiguity, and the field *count* is fixed by the tag. A field
containing `:` or `,` or a run of digits is therefore just content; the
specs feed it framing-shaped text on purpose.

Three smaller cases the encoding has to get right, each of which would
otherwise be a silent collision: a NULL `rich_spans` and an empty one are
`-` and `+0:,` rather than both being "nothing"; a root note and a child
differ by `-` versus `+`; and a note object can never read as a tree
object, because both begin with their own tag. The reader is strict in
both directions — leading zeros in a length, a missing terminator, or
trailing bytes all raise — which makes the encoding a bijection onto its
image rather than merely injective, so a corrupt store says so instead of
handing back a plausible wrong note.

The tag carries a version for the obvious reason: a future serialisation
must produce different hashes for the same content rather than silently
reinterpreting old bytes.

### The tables

`objects(hash, kind, size, body)` is the store: immutable, append-only,
deduped by construction. `note_hashes(note_id, hash)` is the live tree's
working state and dies with its note. `merkle_roots(name, hash)` is the
GC root set — `'live'` is the current tree, every other name is a pin
somebody put there, and a peer's fork point is exactly one row.

`object_edges(parent_hash, seq, child_hash)` is redundant with the
serialisation, which already names an object's children, and the
redundancy is the point: **garbage collection must never have to parse an
object.** A collector that understood `burl-note-v1` in order to free a
`burl-note-v1` object would stop working the day version 2 arrived with
version 1 objects still in the file. Reachability is one recursive CTE
over that table instead.

`size` is the byte length of `body`, stored, and it exists for one
measured reason given below.

### Where the invariant lives, and how it is held

Every mutation in `Burl::Notes` ends in `Merkle#touch!`, which rehashes
the changed note and each of its ancestors and republishes the root.
`#move` touches *both* the old and the new parent, reading the old one
before the `UPDATE`; `#delete` touches the deleted note's parent, because
the note itself is gone and its `note_hashes` row went with it.

That is still an invariant spread over eight call sites, which is exactly
the shape [0015](0015-mcp-server-and-two-writer-burl.md) was bitten by. So
it gets the same treatment and then some: `Merkle#compute` rehashes the
entire tree from the rows with no reference to the recorded state, and
`#consistent?` compares the two. A `touch!` deleted from any mutation
fails a spec — not because the spec enumerates the mutations (it does, but
that would rot), but because the recorded tree stops describing the rows.

The self-healing is deliberately one-sided. A note with **no** hash gets
one on first contact, because `ui/src/burl_ui/demo_seed.cr` inserts rows
with raw SQL and an importer reasonably might too. A note with a **stale**
hash is a bug and stays visible.

### GC composes with `#compact!` rather than sitting beside it

Collection runs inside `Database#compact!`, immediately before the
`VACUUM`, under the same `flock`. Three things put it exactly there.
Deleting object rows returns no bytes — it moves pages onto the freelist,
which is the precise state [0014](0014-reclaiming-space-with-a-measured-vacuum.md)
exists to fix, and only the `VACUUM` turns them back into file size. This
is already the "measurably bloated" moment. And `VACUUM` cannot run inside
a transaction while the collector is a single autocommit `DELETE`, so
neither has to know about the other's locking.

The trap that forced the second half of this, and it is silent: if
`#needs_compaction?` had kept measuring only the freelist, object churn —
which is live rows, not freelist — would never have moved it, the
collector would never have run, and the store would have grown without
bound while the gate reported the file fine. So the gate counts
unreachable object bytes toward the same two thresholds.

That made an autosave-tick question expensive, which is where `size`
comes from. Asking it the way it reads — `SUM(LENGTH(body))` over an
anti-join — is **87 ms** on a 26k-object store, five dropped frames.
Asking it as *everything minus what is reachable*, over the `size` column
and its index, is **3.9 ms**: the only set walked row by row is the
reachable one, which is the live tree plus whatever history was pinned.

### Measured, not assumed

`backend/db/merkle_perf_bench.cr`, 500 notes plus a 32-deep spine.

Hashing on save is measured as a *delta* — the same `set_body` with and
without the hash — because an end-to-end number hides the pre-existing
cost of the `UPDATE` and its two triggers:

| depth | without | with | hashing costs |
|-------|---------|------|---------------|
| 1  | 1.44 ms | 2.87 ms | +1.44 ms |
| 4  | 1.65 ms | 3.34 ms | +1.69 ms |
| 8  | 1.41 ms | 3.68 ms | +2.27 ms |
| 16 | 1.69 ms | 3.90 ms | +2.21 ms |
| 32 | 1.39 ms | 5.47 ms | +4.07 ms |

Sub-linear in depth, and that is not luck. The first version committed
once per level, and a 32-deep `set_body` took **123 ms** against 19 ms at
depth 1 — a per-fsync cost wearing an algorithmic disguise. `#touch!` runs
the whole ascent in one transaction, which is also what stops a crash
leaving upper nodes describing a subtree they no longer contain.

The compaction gate: 8.6 ms on a file with 11k objects and 7.7 MB of
garbage, against 0.01 ms for the two PRAGMAs alone. Once per autosave
tick, which is tens of seconds; it would not be affordable per frame.

Collection itself is the expensive half, and the vacuum is the cheap one:
10,848 unreachable objects (~15 MB) took **1150 ms** to collect and 49 ms
to vacuum and save, taking the file from 17.2 MB to 1.6 MB. Roughly 100 µs
per object freed — proportional to the garbage rather than to the
database, which is why the gate measures the garbage. It is a real stall
on a rare, already-announced write, and if it ever bites, rebuilding the
`objects` table is the faster shape than deleting most of its rows.

A full rehash of every note from the rows is 3.9 ms for 532 notes, which
is what a migration pays once and what `#consistent?` pays whenever it is
asked.

### The diff, and why the read count is what gets asserted

`Merkle::Diff.between` compares two roots and descends only where the
hashes differ; any subtree whose hash appears on both sides is skipped
whole, never read and never parsed. Notes are matched by `stable_id`, so a
note that changed parent is one `Modified` carrying `"parent"` rather than
a delete and an unrelated create — which needs a pass that pairs orphans
globally rather than level by level, since a moved note is unmatched at
different depths on the two sides.

An implementation that walked everything would return exactly the same
answer, so the spec asserts the number of objects **read**: 72 notes on
each side, one changed leaf, fewer than 40 reads. `Merkle#objects_read`
exists for that and nothing else.

`Diff.between_roots` takes two roots in any two stores, *including the
same store twice*. That is what makes the fork point free: pin the root
where two peers last agreed, and "what have I done since" is a diff
against a base that is already in the file, with no separate base store to
keep, invalidate, or get out of step.

## Addendum, 2026-08-23: the field list, brought current to `burl-note-v3`

The addendum above describes `burl-note-v1` and has been two versions
stale since [#40](https://todo.sr.ht/~ninjapanzer/burl/40). It is left
as written — it is the record of what part 5 decided — and this is the
list as it actually stands. `backend/src/burl/merkle.cr`'s `NOTE_TAG`
constant is the authority; this is the summary a reader of the ADR needs
in order not to be misled by the one above.

    12:burl-note-v3,
    <stable_id>
    <parent's stable_id, optional>
    <sort_key> <title> <format>
    <extension, optional>
    <icon, optional>
    <rich_spans, optional>
    <block count> <block hash>...
    <child count> <child hash>...

**v2** ([#40](https://todo.sr.ht/~ninjapanzer/burl/40)) replaced `body`
with the note's block hashes in `ordinal` order — which is what puts
block *identity* inside the tree, so a merge can say "this block
changed" rather than "the text differs somewhere" — and folded in
`icon`, closing half of the gap the addendum above names as a gap.
Attachments are still outside, and [#60](https://todo.sr.ht/~ninjapanzer/burl/60)
is still open for them: `sqlar` is keyed on the local rowid, so what
identifies an attachment across devices is genuinely unsettled.

**v3** ([#169](https://todo.sr.ht/~ninjapanzer/burl/169)) folded in
`notes.extension`, the column [#160](https://todo.sr.ht/~ninjapanzer/burl/160)
added to say which language a `'code'` note is in. Until it did, two
notes differing only in extension hashed identically — same text, one
Crystal and one SQL, and the tree said they were the same note. It sits
immediately after `format` because that is the argument for hashing it
at all: `format` is *how the body is meant to be read*, and for a code
note `extension` is a refinement of exactly that. Hashing one and not
the other says "markdown vs todotxt changes what this note is, Crystal
vs SQL does not".

**It landed before reintegration rather than inside it**, and the reason
is worth recording because it expires. Nothing syncs yet, so no peer
holds a hash anybody has to agree with, and a serialisation bump costs
one local rehash. The same bump after
[#149](https://todo.sr.ht/~ninjapanzer/burl/149) exists costs a rehash
coordinated across peers that disagree about what they hold. Any further
field that belongs in the hash is cheapest to add *now*, and that window
closes with #149.

**The rehash is guarded by the tag, not by `PRAGMA user_version`.** A
rehash changes no schema, so there is nothing structural to probe for —
but there is no need to invent a record of the serialisation version,
because the tag is the first field of every note object precisely so
that a format change is a different hash rather than a silent
reinterpretation of old bytes. `Burl::Migrate` reads it off a note
object the live root reaches, and "cannot tell" means rehash. That also
retired the last unconditional `Merkle#rebuild!` inside a numbered
migration step: `Merkle` speaks the current schema and the current
serialisation, so a step that calls it is asking for whatever `Merkle`
is *today* rather than for its own version. The tree is now built
exactly once, at the end of the run, after every step that can touch a
row or a column it hashes.

## Addendum, 2026-08-25: what is deliberately outside the tree, and the rule

Both addenda above are about the *fields of a note*. This one is about
the other question, which had never been asked in one place and had
therefore been answered three times by accident: **what belongs in the
tree at all.**

It is asked here because of
[#253](https://todo.sr.ht/~ninjapanzer/burl/253) — the personal
dictionary ([0022](0022-spellcheck-is-a-layer-over-the-buffer.md) §3,
[#116](https://todo.sr.ht/~ninjapanzer/burl/116)) is a table of words a
`.burl` has learned, adding one moves no hash, and a drain carries none
across. That was filed as the third such gap after `icon` and
attachments, on the reasonable view that a third silent gap is a pattern
rather than an exception. It is not the same gap, and the difference is
the rule.

### The rule: the tree is over notes, and everything in it hangs off one

`icon` and `extension` are **fields of a note**. Attachments
([#60](https://todo.sr.ht/~ninjapanzer/burl/60)) reach a note in one
hop — `sqlar` rows are keyed `notes/<id>/<filename>`, `shortcuts` and
`note_files` both carry a `note_id`, and `files`/`file_chunks` are the
content those rows point at — so they hang under an existing note object
and their fix is `burl-note-v4`, not a new kind of child. (*What*
identifies an attachment across devices is still the open question the
addendum above names; that is a question about the field, not about
where in the tree it goes.) Every gap this document has recorded is of
that shape, and every one is closed the same way: name the field, bump
the tag, rehash.

The dictionary is not. It belongs to the *database*, so it would have to
be a second child kind under the forest root (`burl-tree-v1`, a child
count and child hashes) — a new object kind rather than a new field, and
the first the tree would have.

Going through `schema.sql`'s eighteen tables and asking which is a
database-level fact somebody *authored*, rather than a note's field, an
index derived from notes, or the sync machinery itself:

| kind | tables |
|---|---|
| notes and their content | `notes`, `blocks`, `blocks_deferred` |
| derived from notes | `notes_fts`, `links` |
| attachments, reached from a note (#60) | `sqlar`, `files`, `file_chunks`, `note_files`, `shortcuts` |
| the tree itself | `objects`, `object_edges`, `note_hashes`, `merkle_roots` |
| the sync relationship, deliberately local | `published_copies`, `imports`, `merge_conflicts` |
| **database-level and authored** | **`dictionary`** |

**The population is one.** "The next database-level fact will follow, so
build the mechanism now" is the strongest argument for doing this, and
it does not survive counting the candidates.

### The decision: `dictionary` stays out, and #253 is closed won't-fix

Four reasons, in the order they carry weight.

1. **The hash is half the mechanism; the drain is the other half.**
   `Import.apply!` merges blocks into notes, a `merge_conflicts` row
   names a note, and
   [0027](0027-the-resolver-becomes-an-editable-three-way-diff.md)'s
   resolver is a three-way diff of note *text*. Putting a word set in
   the hash is one child under the root; making a drain carry it is a
   second, non-note path through every one of those. The tree is over
   notes because the drain is over notes.

2. **It is the smaller of the two open gaps, and it would go first.** A
   serialisation bump is permanent, is coordinated across peers once
   #149 has any, and rehashes every file on the open that lands it. The
   dictionary gap costs *squiggles*: the words are still in the copy
   that has them, and each one is one right-click to re-learn on the
   side that does not. #60's gap costs *files* — an attachment added on
   a copy never travels, and then the copy is deleted. Spending the bump
   on the squiggles first is the wrong order, and it does not even save
   the second bump, because attachments are note-level and need
   `burl-note-v4` regardless.

3. **A copy already forks with the words.**
   [0010](0010-single-portable-file.md)'s claim is that a `.burl` is one
   portable file you can mail to somebody; `publish_copy_to` copies the
   whole file, so it carries every word that was in it. What does not
   travel is a word added *after* the fork, which is a sync question
   rather than a portability one, and 0010 is not owed it.

4. **The words are a convenience, not anybody's content.** 0022 §3
   argues the `language` column out of this table because a column with
   one possible value records nothing; the same is true of provenance.
   Two files' word sets merge to a set with no record of which side
   learned what, which is fine — and is a reminder of what is being
   synced. A note lost in a drain is somebody's writing. A word lost in
   a drain is a red squiggle under a word that is spelled correctly.

### The ticket's stated blocker is not the real one, which is worth recording

#253 says: *"Deletion is the hard half, and it is the same problem
`icon` and attachments have: without a tombstone, a word deleted on one
side comes back from the other."*

That is true of a **union** and false of the tree, and the correction
matters, because otherwise the next person meets the wrong obstacle and
is put off by it. `merkle.cr`'s own header already says why: tombstones
fall out of having a common ancestor — "present in base, absent in mine"
is a delete — and a drain's base is the pinned fork root. A word under
three-way merge is a *boolean per side*, and a boolean three-way merge
has no conflict case at all: if both sides changed it from the same
base, they necessarily changed it to the same value. A word set joined
to the tree properly would therefore merge with no tombstone table, no
conflict rows and nothing for the resolver to ask.

The ticket's other attractive line — "union, no conflicts, unusually
pleasant" — is *more* true than it claims, not less. Note also that it
was written before [#252](https://todo.sr.ht/~ninjapanzer/burl/252) put
a removal verb on screen, which is what would have made a naive union
actively wrong (every word anybody removed, resurrected on the next
drain, silently). Doing it properly avoids that; doing it cheaply no
longer can.

So if this is ever done it is **easier than #253 thinks**. The reasons
not to are cost and ordering, which are the four above.

### What has to change if this is revisited

Not a checklist for a ticket that is closed — the shape, so that the
next reader does not start from the ticket's premise:

- `ROOT_TAG` becomes `burl-tree-v2`, and the root's children become the
  notes *and* one dictionary object (`burl-dict-v1` over the sorted
  words). Every file rehashes; `Migrate`'s tag-guarded rehash already
  fires on exactly that and needs no `user_version` bump.
- `Merkle#consistent?`/`#stale_notes` recompute it, and `Merkle::Diff`
  learns a root child that is not a note.
- `Dictionary#learn`/`#forget` acquire the write-path obligation every
  `Notes` mutation already carries — end in a touch — which is the one
  invariant that class deliberately does not have today.
- `Import.apply!` gains the set merge above, and `Import.report` a
  count, so a drain can say what it would carry.

**Attachments (#60) get the same treatment first**, or this is the
second time a bump was spent on the smaller half.

## Amendment, 2026-09-08: keep-both is superseded, and a different resolver meant a different rule

Part 6 above says overlapping edits "go to a resolver offering
base/mine/theirs, with **keep-both as the default** since it never loses
text", and that "tree conflicts are a *different* resolver". Both
sentences have been answered by implementation, one against the ADR and
one in a narrower way than it reads. Recorded here rather than edited
into §6, so that what was decided in August stays legible beside what
was learned since.

### Keep-both is not the default, and is not offered at all

`Conflicts::Resolution` is `Mine | Theirs | Edited`. There is no
keep-both, and its absence is a decision rather than an omission.

**The engine cannot author it.** `conflicts.cr`'s own argument, made
when the enum had two members: "keep both" is a text merge somebody has
to author, and every shape of it this engine could offer — concatenate,
interleave, mine-then-theirs — is a guess at an ordering the person is
better placed to make by taking one side and editing it. §6's premise
was that keep-both "never loses text", which is true and is not the
whole question: it does not lose text and it does not produce a document
anybody wrote.

**And it was measured, on the other side of the file.**
[#338](https://todo.sr.ht/~ninjapanzer/burl/338) reached the same
conclusion independently for *live* collisions between two writers on
one open `.burl`, where the same doubling had actually shipped. What the
demonstration showed is the part worth keeping, because it is evidence
rather than argument:

- **It was invisible to the person whose text it was.** A doubled line
  is only visible to somebody who notices a line they did not write
  appearing under one they did — and the count went to the *other*
  writer, over the wire.
- **It was permanent.** Nothing in burl could tell a doubled line from
  prose, so nothing could ever offer to resolve it. A resolver's output
  has to be distinguishable from ordinary text or it is not a resolution,
  it is a mess with provenance nobody recorded.

So the collision now keeps exactly one line and files the other where a
person can be shown it — `write_conflicts` for the live case,
`merge_conflicts` for a drain.

**`Edited` is what replaced it**
([#215](https://todo.sr.ht/~ninjapanzer/burl/215),
[0027](0027-the-resolver-becomes-an-editable-three-way-diff.md)). It is
deliberately not keep-both reintroduced: it carries a string a person
actually typed, never one the engine authored. It applies only to a
block conflict, because a note-scalar row — a differing title, icon,
format or parent — has no single span of text to have edited, and
`Conflicts.resolve!` refuses it.

That distinction has a live precondition, and it is worth stating in the
same breath as the decision:
[#455](https://todo.sr.ht/~ninjapanzer/burl/455) — until the Resolution
pane accepts typing, `Edited` can only ever carry the `Diff3` seed the
pane was opened with, which makes it a third label on the same content
rather than a third option. **Keep-both is the right thing to have
dropped only once a person can type**; the alternative to an engine's
guess has to be a person's answer, not an auto-merge with extra steps.

### "A different resolver" meant different semantics, not a different surface

§6's second carve-out reads as a second pane. Paul settled it on
2026-09-08 as the narrower thing: a tree conflict gets a different
**rule** on the same surface. Deletion-loses-to-edit is applied by the
engine — `import.cr`'s block loop in both directions, and the note tier
above it — and the row is still queued so a person sees that it
happened (`conflicts.cr`'s note on the resolved kinds). There is no
separate tree-conflict pane, and one is not owed.

The reason it reads as satisfied rather than as a compromise: what §6
wanted from "a different resolver" was that a subtree not be silently
lost to somebody else's delete, on the grounds that resurrecting one is
recoverable and the alternative is not. A rule that resurrects it and
records that it did delivers exactly that, and a second pane would only
be asking a person to confirm the answer the ADR already fixed.

### The rest of §6 is implemented

Recorded because this ADR predates all of it and §6 still reads as a
plan. The three tiers are `Import::Pass`'s block loop — a block only one
side touched is not a conflict, `Diff3.merge` for the non-overlapping
case, and a queued row for the rest — with `Blocks#merge_buffer`
carrying the same three tiers for the live-writer case. The merge base
is the pinned fork-point tree, as §6 says it would be, through
`Import.discover_base` and the `fork:`/`import:` pins whose lifetimes
[0026](0026-merkle-roots-are-named-roots-with-lifecycles.md) tabulates.
The `rich_spans` carve-out is real and coarser than designed, for the
reason §6 predicted — the block-local column still has no production
writer ([#401](https://todo.sr.ht/~ninjapanzer/burl/401)). Titles resolve
before the link graph is rebuilt, and `import.cr` cites this section by
name where it does so. A conflict does not block the drain.

[#69](https://todo.sr.ht/~ninjapanzer/burl/69) is closed on that
survey. What remains of §6 is #455 and #401, both of which have their
own tickets.

## Amendment, 2026-09-08: the population is no longer one

The 2026-08-25 addendum above asks what belongs in the tree at all,
answers it with a rule — the tree is over notes, and everything in it
hangs off one — and then declines to build the second-child-kind
mechanism a database-level fact would need. Its argument for declining
is a count:

> **The population is one.** "The next database-level fact will follow,
> so build the mechanism now" is the strongest argument for doing this,
> and it does not survive counting the candidates.

**It is two, and arguably four.**
[#49](https://todo.sr.ht/~ninjapanzer/burl/49) — portable per-file
settings — is a second: a `file_settings` table is a database-level fact
somebody authored, hanging off no note. Inside the same ticket, the
expected peer set is a third by the same test, and embedded font blobs a
fourth, made worse by the fact that neither attachment tier will hold
them (`sqlar`'s `CHECK (name = 'notes/' || note_id || ...)` and
`note_files_gc_delete` both refuse a blob no note owns), so they cannot
even reach a note in one hop the way #60's attachments do.

**Nothing here was wrong when it was written.** The count was taken
against `schema.sql` as it stood, it was honest, and the tree overtook
it — the same species as
[#69](https://todo.sr.ht/~ninjapanzer/burl/69), whose "what already
exists / what is missing" inventory was accurate on the day and fiction
three weeks later. Recorded as an amendment rather than an edit for that
reason: the argument is worth reading in the state it was made.

### What this changes, and what it does not

**Only the count changes. The decision it supported was about
`dictionary`**, and the four reasons behind that decision transfer
differently — so they are taken one at a time rather than tallied, which
is both more useful and checkable:

- **Reason 1 — "the hash is half the mechanism; the drain is the other
  half" — transfers, and it is the structural one.** It is *phrased*
  with a word set as its example, but the principle is not about words:
  *the tree is over notes because the drain is over notes.* That holds
  for any database-level fact, `file_settings` included. Re-measured
  2026-09-08 while reading #49 — `Merkle.serialize_note`'s field list is
  `stable_id`, parent, `sort_key`, `title`, `format`, `extension`,
  `icon`, `rich_spans`, blocks, children, with nothing database-level in
  it; `import.cr` contains **zero** `sqlar` or attachment references, so
  a drain does not carry them at all; and `merge_conflicts` names a
  note. **Anything database-level joining the tree needs the first
  non-note path through all of that**, and that obstacle is exactly as
  large as it was in August.
- **Reason 2 — "the smaller of the two open gaps, and it would go
  first" — does not transfer.** It is an explicit dictionary-versus-
  attachments comparison, and "the dictionary gap costs *squiggles*" is
  a cost argument about words. `file_settings` is neither of the two
  things being weighed.
- **Reason 3 — "a copy already forks with the words" — transfers in
  form, and argues against needing the hash at all.** A copy forks with
  the settings too, so [0010](0010-single-portable-file.md)'s
  portability delivers #49's headline — open it on another machine and
  it looks the same — with no hashing involved. What a copy does not
  carry is a change made *after* the fork, which the addendum correctly
  calls a sync question rather than a portability one.
- **Reason 4 — "the words are a convenience, not anybody's content" —
  does not transfer.** It is false of a peer set and arguable about a
  font somebody chose for a notebook.

**So this amendment decides nothing about #49.** It records that the
count is no longer one and that `dictionary`'s decision does not follow
from that count alone. A ticket wanting a second child kind under the
forest root inherits neither a yes nor a no: it has to argue **reason
1** on its own merits, and reason 1 is untouched. That is a smaller
obstacle than "the population is one" implied — the mechanism now has
more than one candidate to pay for — and a larger one than "the count
changed" might suggest, because the count was never the hard part.

### One question this does not answer, flagged so it is not lost

`notes.view` (#325, `to_v14`) put note-level *presentation* state
deliberately outside the content hash, and `schema.sql` gives the
reason: *"two files whose only difference is that one of them is looking
at the matrix have not disagreed about anything a merge could resolve,
and every answer to that non-conflict is somebody else's screen changing
under them."* #49 proposes the opposite for a pinned font, on the
grounds that otherwise "two devices silently disagree about presentation
forever" — and #49 was filed three weeks before `view` landed.

Both cannot be right about presentation state. Whoever builds #49 owes
either an argument for why a font differs from a view, or an explicit
acceptance that resolving a settings difference changes somebody's
screen. It is not settled here because it is not a question about what
belongs in the tree; it is a question about what a merge should do once
something is in it.

## Amendment, 2026-09-08: the second child kind is built, as a field of the root, and one claim above is corrected

[0040](0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md)
answers the two things the amendment above left open. Reason 1 — the
drain is the other half of the mechanism — is argued there on its own
merits for `file_settings` (#49) and turns out to be one merge
function rather than five surfaces, because a pinned setting is not a
view and per-key last-writer-wins is available. The question this
amendment flagged ("whoever builds #49 owes either an argument for why
a font differs from a view, or an explicit acceptance") is answered
with the argument, ratified by Paul on 2026-09-08: a pin is an authored
statement about the file and a view is state of the session.

Two corrections to the 2026-08-25 addendum, both measured while
building against it:

- **"`Migrate`'s tag-guarded rehash already fires on exactly that and
  needs no `user_version` bump" is false for a `ROOT_TAG` bump.**
  `Migrate.live_tree_current?` reads the first *note* child's tag
  (`Merkle.tag_prefix("note")`) and never the root's own. Moving
  `burl-tree-v1` to `v2` alone rehashes nothing; the step that moves it
  has to drop the `'live'` root (0025, rule 4). 0040 §8 has the
  measurement, and the probe's narrowness is #439's.
- **The second child kind does not need to be a child.** The sketch
  above — "the root's children become the notes *and* one dictionary
  object", with `Merkle::Diff` learning a non-note child — is more
  expensive than putting the hash in its own field of the root object.
  A field leaves `parse_root`, `Diff.between_roots`, `Checkout.apply!`
  and `live_tree_current?` untouched while `object_edges` still carries
  the hash for GC. 0040 §5 is the shape; if the dictionary is ever
  revisited it should copy it.

One thing the rule-1 argument predicted that did not happen: the §6
ordering (titles before links) was expected to be the constraint a
non-note step had to thread through `Import.apply!`. It is not in that
path at all — the drain writes rows with plain SQL and the link pass
runs after commit (0040 §6). The ordering is real and is enforced
elsewhere.

## Amendment, 2026-09-14: an object hash never appears in an object's body, and every hash column is 32 bytes

Ticket [#542](https://todo.sr.ht/~ninjapanzer/burl/542). Two changes
that are one change, and the sentence that carries both:

> **An object hash never appears in an object's body; it is an edge. A
> hash that names no object appears as hex.**

`burl-note-v5` and `burl-tree-v3`. Where a note object carried
`<block count> <block hash>... <child count> <child hash>...`, it now
carries `<block count> <child count>` and nothing else — `object_edges`,
ordered by `seq`, is the one copy. A root keeps a bare `+`/`-` marker
where its settings hash was. The field list in the 2026-08-23 addendum
above is two versions stale again and is left as written, for the reason
that one gives.

The second half of the rule is what keeps `file.content_hash` and
`link.content_hash` inline. Those name rows in `files`/`sqlar`, not in
`objects`, so there is no edge for them to be, and they stay 64 hex
characters — on the wire (`GET /file/<sha256>`, [0034](0034-a-burl-is-served-over-http-to-a-burl.md),
[0038](0038-re-hydration-is-a-fetch-by-content-hash.md)) and in their
own columns.

### What was measured, because the premise in #542's own title was wrong

The ticket is titled *"the object store spends its bytes on note
versions, not roots"* and that is right. On the author's notebook the
day this landed, 117,450,478 bytes:

| | |
|---|---|
| `objects` + `object_edges` + their two indexes | **93.5 MiB — 84.7% of the file** |
| a note object's stored body, average | **13,477 bytes, of which 319 is the note** |
| edges per note object, average | 193.5 |

**The hashes were 97.6% of a note object.** A root costs about 1 KB and
fourteen edges; the premise that roots are the cost is true and was
never the binding one.

### The invariant moved, and it is the load-bearing consequence

**An object is no longer stored under the SHA-256 of its `body`.** It is
stored under the SHA-256 of its *preimage*: the body, then every object
hash it names, in edge order, each framed as a hex netstring exactly as
it used to be. `Merkle::Blob.of` is the only thing that composes it, so
the two cannot drift, and `merkle_spec`'s "stores every object under the
hash of its own preimage" is the restated form of the example that used
to say *bytes*.

**The hash still covers every block hash and every child hash.** A
scheme where it did not would hash two notes with different blocks
identically, and the Merkle tree's whole claim — descend only where the
hashes differ — would be false. For an object with no edges (a block, a
settings object) the preimage *is* the body, so the older sentence is
still exactly true of them.

The injectivity argument in "Why it is injective" above is unchanged:
every variable-length field is still preceded by its exact byte length,
the field count is still fixed by the tag, and the two counts that
replaced the two lists are themselves netstrings.

### `object_edges` becomes the only copy, and its original reason is why

The 2026-08-15 addendum argues that `object_edges` duplicates what
`objects.body` already says, and that **the redundancy is the point:
garbage collection must never have to parse an object.** That property
is untouched, and it is precisely why the surviving copy is this one.
`REACHABLE_CTE` did not change by a character.

What did change is which artefact answers *where do the blocks end and
the children begin*. The answer is **the body's two counts**, and this
is not a new convention — it is the one `#root_edges` and
`.parse_root_object` have followed since [0040](0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md),
where a root's settings hash and its child notes already shared one
flat ordered list with no kind column.

**`objects.kind` is deliberately not that schema.** It is an index and a
good one — `Migrate.live_tree_current?` selects the note subset with it
— but `Import.apply!` copies it verbatim out of a received file, and
`.tag_for_kind` says outright that kind and tag are two records of one
fact that can disagree. The body is covered by the hash the object is
stored under; the kind column is not. **A partition read off the body
cannot be lied about without changing the hash.**

### Hashes are 32-byte BLOBs in the seven tables that hold one

`objects`, `object_edges`, `merkle_roots`, `merge_conflicts`,
`note_hashes`, `published_copies`, `imports`. Hex stays the in-process
type and the wire type; `Merkle.bin`/`Merkle.hex` are the only boundary.

**`objects.body` stays TEXT, and this change made that argument stronger
rather than weaker.** The schema's own comment says `body` is TEXT so
that `SELECT body FROM objects` in stock `sqlite3` shows a readable note
— [0011](0011-sqlite-lean-tail-polyglot.md)'s recovery ladder, worth
more than type purity. Binary hashes *inline* would have forced the
column to BLOB and destroyed that. Taking them out entirely leaves the
body as prose. It is also what keeps `Merkle#tag_mismatches` able to
read an object's tag with `substr`/`instr` in SQL.

### Migration 21: rebuild from the live tree, drop everything else

Paul's decision, 2026-09-13, in his words: *"this is essentially alpha
software so cross version is meaningless"*, and *"pick rebuild and
drop"*. `notes` and `blocks` are the source of truth for live content,
so `Migrate.to_v21` clears `objects`, `object_edges`, `note_hashes` and
`merkle_roots` and the rebuild at the end of `Migrate.run` refills them.

**Every checkpoint, retention snapshot and fork pin in every existing
file is gone the once**, and a published copy not yet drained loses its
merge base and must be re-published. A drain attempted across the
boundary is refused — before any object is parsed — and `import_spec`
asserts that ordering rather than assuming it.

**One thing it destroys that the ticket did not enumerate**: an
unresolved `merge_conflicts` row names its three sides by object hash,
those objects are about to go, and keeping them alive would keep
*unreadable* objects alive, since rule 4 is that no old-tag object is
readable afterwards. The queue is cleared and the count is **announced
on stderr** rather than dropped silently. Measured on the only real
notebook anybody has: zero rows. That is an argument for the choice
being cheap, not an argument that the case does not exist.
`write_conflicts` is untouched by any of it, and the asymmetry is
#338/#361's: it stores `theirs_text` as TEXT and names no object,
because the write that lost was never applied.

### Rule 4: no cross-version read path

`.parse_note` and `.parse_root_object` read exactly one tag each. The
read-forward arms for `burl-note-v2`/`v3` ([#387](https://todo.sr.ht/~ninjapanzer/burl/387))
and `burl-tree-v1` are gone, **and `burl-note-v4` with them** — keeping
two while dropping the newest would be an inconsistency nobody could
explain later, and after migration 21 the population of all three is the
same: zero.

`Merkle#restated` (#479), which repairs `Checkout.revert!`'s
`rebuilt == target` equality across a tag bump, is **kept and its
non-identity population is empty**. Deleting it would mean rediscovering
#479 the hard way.

> **Amendment, 2026-09-24 — rule 4 is enforced at EVERY bump, not only at
> migration 21** ([#563](https://todo.sr.ht/~ninjapanzer/burl/563)).
>
> This section used to end with *"The next bump may not carry a
> rebuild-and-drop"*. That sentence was true when written and is the
> premise that expired: two bumps followed without one — `v5`→`v6`
> (#538) and `v6`→`v7` (#525) — because both rely on the rehash, which
> reads the tag off the **live** tree and rewrites only that. Nothing
> dropped what the previous tree left behind.
>
> So rule 4 held *at* migration 21 and stopped holding afterwards, and
> the gap is not theoretical. Measured on a crashing notebook: 94
> `burl-note-v5` objects beside 95 `burl-note-v7`, under two v5-era
> roots — one orphaned and **one still pinned as a checkpoint**.
> `.parse_note` refuses them, and a reader that reaches one raises
> `Merkle::Error` past every rescue in the app.
>
> `Migrate` therefore drops every object whose tag is not the current one
> for its kind, on open, **guarded on such objects being present rather
> than on a `user_version`** — a tag bump deliberately carries no version
> bump, so a number would not fire on the file this was written for. The
> closure is upward: anything naming a dropped object is dropped with it,
> because a current-tag root whose notes have gone raises *"no object
> …"* from the same reader instead, which is the same defect wearing a
> different message.
>
> **It destroys history, and that is the accepted cost rather than an
> oversight.** A checkpoint or a `history:` pin whose objects predate the
> current tags cannot be restored to by any build that can read the file,
> so keeping the row would preserve only the *offer* of a restore that
> fails. Every loss is announced on stderr, named and dated, in migration
> 21's voice.
>
> **This is an ALPHA policy and it has an end somebody else will set.**
> Paul, 2026-09-24: *"we are still in alpha so its fine to lose history
> but at some point we will bankrupt all these versions"* — at that point
> the tag and schema history collapses into one baseline, and **after it
> a bump must preserve history rather than drop it.** The bankruptcy is
> not designed here and is not work in flight; it is recorded so the next
> person bumping a tag does not inherit drop-on-bump by copying this
> paragraph. Ask whether the baseline has been taken before reaching for
> the drop.
>
> **And the drop is not a fix for #563's crash.** It removes residue left
> by past bumps. The crash is caused by a **stale writer** — a long-lived
> `burl-mcp` pinned to an older build writes objects in *its* `NOTE_TAG`
> into a file a newer build has migrated, and points `note_hashes` and
> the live root at them. Reproduced deterministically: `burl-mcp` 1.53.0
> (`burl-note-v6`) appending one line to a note while `burl-ui` 1.55.0
> has the file open kills the UI through `Guidance#object_for` →
> `Merkle#note_guidance` → `#note_object` → `.parse_note`. A drop cannot
> prevent that: it runs at open, and the writer is still attached.

## Consequences

**What this buys.** Rename stops breaking links, and `resolve_title`'s
silent "lowest rowid wins" among duplicate titles becomes a recorded choice
rather than a re-guess. Backlinks reach a paragraph. Todo.txt lines get
identity. Sibling order converges. Conflicts become rare enough that the
resolver is a fallback rather than a workflow. Change detection, merge
base, and history come from one mechanism instead of three. And none of it
requires a server, a service, or a subscription.

**What it actually costs.**

- **The per-block editor** (part 3). The largest single item, and the one
  that decides whether part 3 happens at all.
- **The transport** — discovery, pairing, authentication, framing,
  resumption.
- **The resolver UI**, doubly so because tree conflicts need their own
  variant that a text merge cannot serve.
- **Object-store GC**, which has to be reconciled with 0014's `#compact!`
  rather than bolted beside it. *Done — it runs inside `#compact!`, and
  the addendum above records the silent trap that forced the compaction
  gate to change with it.*

What it does **not** cost much, which the first draft of this ADR
overstated: hiding the id (eight call sites, per-line tokenising already in
place); block maintenance (`sync_links!` already runs a full linear
`WikiLinks.extract` on every flush and early-returns when unchanged); and
counter discipline, which part 5 deletes rather than pays.

**Gotchas — one-line fixes, silent if missed.** `links` gaining block
granularity means multiple rows per `(src, dst)` pair, so `#backlinks` and
`#links_out` — both plain `SELECT n.*` relying on the primary key for
uniqueness — start returning a note once per mention unless they get
`DISTINCT`. Embedded ids become FTS tokens since `notes_fts` indexes the
raw `body`; cosmetic, but surprising the first time. Cross-table triggers
break `notes_set_updated_at`'s stated recursion premise (part 3). And there
is still no migration tool: `Note.from_result_set` and
`Notes::RETURNING_NOTE` read `notes` positionally, so new columns append at
the end, per schema.sql's own comments.

> **Addendum, 2026-08-15 — the delimiter question below is settled**
> (ticket #43). `::` stays, and the ambiguity is resolved by **parsing
> from the right against a fixed shape** rather than by escaping: a link
> is bound only when its target half ends in `::` followed by exactly 32
> lowercase hex characters. Everything else is text.
>
> That makes `[[C++::the basics]]`, `[[Thing::deadbeef]]` (too short) and
> `[[Thing::<32 uppercase hex>]]` all ordinary unbound links whose titles
> happen to contain `::`, while `[[C++::the basics::<32 hex>]]` binds with
> the target `C++::the basics`. A future block-properties feature can use
> `::` freely for the same reason.
>
> One accepted collision, recorded rather than defended: a title that
> genuinely ends in `::` plus 32 lowercase hex characters parses as bound.
> Nothing distinguishes it, and nothing plausibly produces it.
>
> `[[::<32 hex>]]` is **not a link at all** — the text half is required, or
> ADR-0011's recovery ladder shows a reader meaningless identifiers, which
> is the whole reason both halves are stored.
>
> `Burl::WikiLinks` is the only implementation of this rule, as it already
> was for the link rule itself.

**What stays open.** ~~Whether `::` is the right delimiter~~ — settled
above. Titles are free
text and may contain it, so the id parses from the right or gets escaped,
and Logseq's use of `::` for properties would collide with any future
block-properties feature. Whether the session extension earns its bindings
(#47). And whether Android's `DocumentsProvider` genuinely refuses
random-access writes, which the transport design should confirm rather than
inherit from this ADR.

## Amendment, 2026-09-16: a note's archived state is inside the hash, and a fixture decided it

Ticket [#538](https://todo.sr.ht/~ninjapanzer/burl/538). `burl-note-v6`
adds one netstring — `"0"` or `"1"` — after `rich_spans` and before the
attachment lists. `notes.archived` is the flag that decides whether a
note may be written to; the field list in the 2026-08-23 addendum is now
three versions stale and is left as written, for the reason that one
gives.

**Why it is in the hash rather than beside it, and the answer is a
measurement rather than a principle.** `archived` looked like a
candidate for the treatment #411's Q14 gave authorship — stored
verbatim, deliberately outside the hash — and the way to tell the two
cases apart was to build the case that separates them and run it both
ways.

Archive a note on a published copy, drain the copy home. With the flag
outside the hash the note arrives at home **inside the root `Archive`
section and still editable**: `parent` has been hashed since the
beginning, so the reparent travels on its own, while the flag does not
— the two halves of one decision arriving separately. With the flag
inside, both arrive. `backend/spec/archive_drain_spec.cr` is that
fixture, and its assertion is the one that was false before the bump.

The direction is copy → home and not the reverse, which is not a
detail: `Database#import_from!` refuses a source that was never
published from the importing database, so home → copy is not a verb.

**And the sibling question it does NOT answer.** #538 also rules that an
edit arriving for a note archived at home is queued in `merge_conflicts`
rather than applied. That behaviour is unbuilt, and measuring it both
ways returned byte-identical outcomes: theirs never writes `archived`,
so it is an uncontested scalar mine changed alone and nothing collides;
the block edit is uncontested from the other side, so it applies.
**Hashing the flag changes what a note object says and nothing about
which fields collide.** It is a rule somebody writes in `Import`, not a
consequence any storage choice produces — recorded here because #538's
acceptance criterion presents it as the latter, and a reader arriving
from that criterion will otherwise look for it in this serialisation.

## Amendment, 2026-09-21: a note names a guidance object, and the body says only whether there is one

Ticket [#525](https://todo.sr.ht/~ninjapanzer/burl/525). `burl-note-v7`
adds a single `+`/`-` marker after `archived` and before the attachment
lists, and the guidance object's hash becomes the note's **first edge**.
It is the seventh note serialisation and the third in a week; the field
list in the 2026-08-23 addendum is now four versions stale and is left
as written, for the reason that one gives.

**The marker is not the hash, and that is #542's rule rather than a
choice made here.** Since `burl-note-v5` no object hash appears in an
object's body — it is an edge, and the body carries whatever count or
marker partitions the edge list. So a note says *whether* it carries
guidance exactly as a root says whether it has pins, and a reader
recovers the hash from edge 0. The partition rule for a note's edges is
now: the guidance object when the marker is `+`, then `block_count`
blocks, then `child_count` child notes.

**Guidance is an object of its own kind whose members are ordinary
`'block'` objects, and that is the whole reason this shape was chosen.**
Paul ruled on 2026-09-12 against a guidance *note*: a tree node carries
the full MCP write surface, so an agent working from the tool schemas
alone could rename, move or reparent the thing holding the instructions
it is about to follow. The alternative to an object was a scalar field,
and a scalar can only take last-writer-wins — which on prose silently
discards one side. Blocks are what `Import`'s three-way merge is written
over, so guidance made of blocks merges line by line through the same
code rather than a second copy of it.

**What that reuse actually cost, measured rather than asserted.**
`Import::Pass#merge_blocks` became `#merge_rows` with its body unchanged:
every line of the four text tiers and the rich-spans carve-out is pure
over a block row. Everything note-specific was at the edges — which
table the rows come from, which they go back to, and whether the note is
a smart view — and those are the two callers' business now. Nothing in
the tiers had to change to serve a second block set.

**One thing a drain cannot yet do, and it refuses rather than guessing.**
A guidance line's three sides are ordinary block objects, so
`Import.assert_conflict_kinds!` finds a queued guidance conflict
well-formed — it checks `objects.kind`, and the kind really is `block`.
But `merge_conflicts` carries no column naming which block set a row
belongs to, and `Conflicts.resolve!` writes through `Blocks#set_text`,
which is `blocks` only: `Theirs` and `Edited` would raise on a person's
click and `Mine` would silently succeed and stamp the row resolved. The
drain therefore refuses at queue time, naming the mechanism. Paul ruled
on 2026-09-21 that the fix is a **column on `merge_conflicts`** rather
than a second queue table — one queue, one resolver, one gutter surface,
and not a third table answering `count: 0` about the other two the way
#365 already found `merge_conflicts` and `write_conflicts` doing.

**And the cost this bump carries that the two before it did not.**
`Migrate.to_v23` creates a table and rewrites no row, so unlike
migration 21 it does not clear the object store. The live tree rehashes
off the tag, as #538's did — but objects written under `burl-note-v6`
and reachable only from a checkpoint, a retained history root or a fork
pin stay in the store, and `.parse_note` reads exactly one tag. See the
2026-09-21 note in `Merkle#restated`'s header for what that means for a
revert to a pre-upgrade target; it is the case that method exists for,
and #542's rule 4 is what took its ability to answer away.

That is filed as [#565](https://todo.sr.ht/~ninjapanzer/burl/565), with
the three arms that establish it. It was ruled on 2026-09-21 as
**accepted rather than fixed** — a pre-upgrade target stays
unrevertable and #153's verb inherits the constraint — and **reopened
the same day**, because that ruling rested on the claim that nothing
outside the specs calls `Database#revert_to!` and `play.cr:100` does.
With a real caller in view, a parser that dispatches on the tag it
actually finds became the live candidate. **Read the ticket for what
was finally decided**; what this ADR is recording is that a tag bump
leaves older objects unreadable and that `Merkle#restated` can no
longer do the job #479 built it for.

One phrasing to avoid, since it circulated and sounds like a fix:
clearing the object store on every bump does make `#restated`'s
invariant true again, and it does so **by emptiness**. It does not
repair a revert to a pre-bump root; it deletes the root being reverted
to.

**And what a bump costs on the largest notebook here, measured rather
than estimated** (34.9 MB, 137 notes, ~25,000 blocks, on a quiet box,
three trials each): the first open under the new tag takes **0.28–0.29
s** against **0.04 s** for a steady-state open, so roughly a quarter of
a second, once. The file grows 8,070 → 9,523 pages, and `dbstat`
decomposes that as **+2.04 MB of `object_edges`**, +52 KB of `objects`,
and **+3.80 MB of freelist** that a later compaction reclaims — every
other table byte-identical. The durable cost is the edge table, because
the 137 rebuilt note objects re-name all ~25,000 of their blocks as
edges while the old note objects keep theirs. Block objects are not
duplicated at all: they are content-addressed and their bytes did not
change.

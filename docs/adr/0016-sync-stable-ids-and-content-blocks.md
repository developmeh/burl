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
  rather than bolted beside it.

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

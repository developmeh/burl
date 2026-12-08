# 0037. A stripped export keeps the handle and leaves the bytes, and absence is a named state

## Status

Accepted — 2026-09-05. Built: `Burl::Strip`, `Database#publish_stripped_snapshot_to`,
a `burl-backend snapshot` verb, `Attachment::Presence`, and what the UI and
the MCP server say about an absent attachment. Re-hydration is described
here and **not** built, deliberately — the same shape
[0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
used for its own phases 2 and 3.

Amended 2026-09-05, without reversing a decision. **Re-hydration is
built**, in [0038](0038-re-hydration-is-a-fetch-by-content-hash.md)
(#337), and §8's two open questions are answered there: a re-hydration
writes no `note_files` row, so `role` is not its question (0038 §2), and
the bytes land in tier 2 because a stripped file cannot know which tier
they left — §2's one-absent-shape property is exactly why (0038 §3).
§8's three "what this decision owes the future" all held. The one that
turned out to matter most is not on that list: **the handle is
computable by a stranger**, which §2 bought by minting it with a hash
rather than inventing an identity, and which is the entire reason a
fetched answer can be verified without trusting the host.

*(The heading above read "0035" from this file's first commit — a
transcription slip, corrected on the same date. `status-check.sh` reads
`## Status` and never the heading, so nothing was checking it.)*

Extends [0011](0011-sqlite-lean-tail-polyglot.md) with a second, lighter
thing a `.burl` can be, without changing what a `.burl` is; inherits
[0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)'s
publication mechanics and its relatedness rule unchanged; and borrows
[0023](0023-icons-are-shaders-the-burl-carries.md)'s dormancy shape —
present, described, not usable — for what an absent attachment is.

## Context

[#333](https://todo.sr.ht/~ninjapanzer/burl/333), in the owner's words:

> I wanna add an export option that leaves attachments behind. I wanna
> allow the file to be compacted when exported and while I don't want the
> attachments deleted I don't wanna always carry the data around so we
> need a handle without the data that is reliable

Four requirements, and the fourth is the one with a design in it: an
export, compaction, **nothing deleted from the source**, and a handle
that is *reliable*.

Reliability is the easy one, because burl already has the right answer to
it and has had since D5. `files.content_hash` is a SHA-256 of an
attachment's bytes, and a content hash **names** the bytes rather than
pointing at them — so it cannot go stale, cannot be ambiguous about which
file it means, and verifies on the way back in. Nothing else burl stores
about an attachment has all three properties.

### The ticket's premise is half true, and the false half is the common case

#333 frames the work as small, and the frame is worth quoting because it
is exactly right about tier 2 and exactly wrong about everything a real
user has:

> `files` holds `content_hash`, `name_hint`, `mime`, `size_raw`,
> `size_stored`, `codec`; `file_chunks` holds the bytes; `note_files`
> holds `note_id`, `file_id`, `role`. So "a handle without the data" is
> `files` and `note_files` **without** `file_chunks`. An export that
> leaves attachments behind copies every table except one.

schema.sql has **three** attachment shapes, not one. `Burl::Attachments`
routes between them by size:

| tier | table(s) | when | has a content hash |
|---|---|---|---|
| 1 | `sqlar` | at or under 64 MiB | **no** |
| 2 | `files` + `file_chunks` + `note_files` | above 64 MiB | yes |
| — | `shortcuts` | above the link threshold | not applicable |

A tier-1 row holds `filename`, `mime_type`, `sz` **and** `data` in one
row, with no hash anywhere in it. And tier 1 is not the edge case; it is
very nearly the only case:

- `Attachments::SQLAR_MAX_BYTES` is 64 MiB, `sqlar`'s own
  `CHECK (sz <= 67108864)`, so everything smaller than that is tier 1;
- `Settings`' link threshold is **capped at 64**, so anything larger is
  linked rather than embedded — `App#attach_file!`'s own comment states
  the consequence: "this flow can only ever produce tier 1 or a shortcut".

So the desktop app, the only way most attachments ever get into a `.burl`,
**cannot produce a tier-2 attachment at all**. Measured on the author's
live database, 2026-09-05: **2 rows in `sqlar` totalling 75,690 bytes, 0
rows in `files`, 0 rows in `file_chunks`.** An export built to the
ticket's description would have run, reported success, and stripped
nothing whatsoever.

That is the finding this ADR exists to record, because the premise is
persuasive and checking it took one query.

### What #60 actually says, read against the schema as it is now

#333 asks whether `files.content_hash` settles the identity question
[#60](https://todo.sr.ht/~ninjapanzer/burl/60) calls "genuinely
unsettled", and suggests #60's remaining work might be smaller than it
looks.

It is not. #60 is narrower than #333 read it and is **correct as
written**, in the same words:

> Hashing an attachment therefore means deciding what identifies it
> across devices — content hash is the obvious answer for `files`, which
> is already content-addressed and deduped, but **`sqlar` needs its
> own**.

It names the split. `files.content_hash` settles tier 2 and #60 says so;
`sqlar` has no content hash, and #60 says that too. The comment does not
predate the schema, and there is no half of it to close. What this ADR
contributes to it is smaller and more useful than a closure: the function
that mints an identity for a tier-1 attachment now exists and is
exercised, so whoever takes #60 has that part written and argued rather
than open.

### The property that makes any of this safe

**Stripping is invisible to the merkle store.** `Merkle#serialize_note`
reads no attachment table — a grep for `Merkle|touch!|ensure_hash` across
`attachments.cr` and `attachment.cr` returns nothing, which is #60's
other finding — so removing every byte of every attachment moves no hash
at all.

Under [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
§2, two `.burl` files are reintegrable exactly when their `merkle_roots`
sets intersect on a non-trivial tree. A stripped snapshot is a
`VACUUM INTO` of its source with some rows removed from tables the tree
does not read, so it names **every root its source names, identically**.
The intersection is not merely non-empty; it is total. So a light copy
can be carried somewhere, edited, and drained back on exactly the terms
every other copy gets.

This is free today and it is free by accident. **The moment #60 puts
attachments in the hash it stops being true**, silently, and in the worst
direction: a stripped copy and its source would differ in every note that
carries a file, and a drain would read that as edits to reconcile.
`strip_spec.cr` asserts the identity of the two root sets for that
reason — so the day #60 lands, this fails rather than rots.

## Decision

### 1. A stripped export is a publication, and the source is only ever read

`Database#publish_stripped_snapshot_to(path)` is 0034's
`#publish_snapshot_to` with one step added, and the step happens **on the
copy**:

    VACUUM INTO <hidden sibling temporary>   # a read txn on the live connection
    Strip.apply!(<temporary>)                # the only new step
    PRAGMA journal_mode = WAL
    append the lean ZIP tail
    rename(2) into place

Every guarantee 0017 and 0034 established carries over unchanged, because
none of them is touched: `VACUUM INTO` sees committed WAL content with no
checkpoint, `@path` and the pool and a running app are untouched, the
observer sees a whole file that then stops changing.

**Nothing is deleted from the source, and it is asserted by hashing the
file** rather than by counting rows. A row count would pass for a strip
that ran against the live database inside a transaction that was rolled
back, or one that vacuumed it; a SHA-256 of the file before and after two
consecutive stripped publications would not.

**A third verb rather than a flag on the second.** `#publish_snapshot_to`
is what `Burl::Serve` hands a LAN client and its contract is "the whole
database, complete by construction" (0034 §1). A boolean parameter on it
would put a way to serve an incomplete file one typo away from the
server's own call site.

### 2. The strip promotes tier 1 rather than hollowing it out

Since a tier-1 row has no handle to keep, the export **mints** one, by
hashing the bytes on the way out — inflating first where the row is
stored compressed, so the hash is over the *original* bytes. Each `sqlar`
row becomes a `files` row (`content_hash`, `name_hint`, `mime`,
`size_raw`, `size_stored = 0`, `codec = 'stored'`) plus its `note_files`
row and **no** `file_chunks`; then `sqlar` is emptied. Tier-2 rows keep
their `files` row and lose their chunks.

Hashing is not a cost reluctantly paid — it is what makes the handle
reliable. A tier-1 file and a tier-2 file of identical content get the
same `content_hash`, because both are `Digest::SHA256` of the original
bytes, which is precisely what `Attachments#add_chunked` already
computes. And after the promotion there is exactly **one** shape for "a
handle with no bytes", so the predicate that recognises it is one
expression and a future re-hydration has one shape to fill.

Three alternatives, all worse:

- **Empty `sqlar.data` in place.** `data` is `BLOB NOT NULL`, so it would
  have to be `X''` — and then `length(data) != sz`, which is exactly the
  condition `sqlar_uncompress()` reads as *compressed*. The stock
  `sqlite3 file.burl -A x`, the recovery-ladder tool 0011 builds tier 1
  for, would extract a corrupt file and report nothing wrong. There is
  also nowhere in the row to put a hash.
- **Delete the `sqlar` rows.** Honest to the archive and useless: the ask
  is a handle that survives, and this is the tier every real attachment
  is in.
- **A fourth table, or a `content_hash` column on `sqlar`.** Both are
  schema changes, so both are a `user_version` bump and a `Migrate` step
  running against every `.burl` anybody has — to describe a state that
  only ever exists in a file burl itself just wrote. The promotion needs
  no schema change at all.

What the promotion costs, stated rather than buried: a stripped
attachment reports `Kind::Chunked` where the original said `Sqlar`, and a
re-hydration would put the bytes back in tier 2. The content is
identical and the hash proves it; the tier is a storage decision the
schema makes by size, and bytes that are not there do not need one.

### 3. Compaction is `VACUUM`, and it is a correctness requirement

`Strip.apply!` ends with a plain `VACUUM` on the copy. That is the "allow
the file to be compacted when exported" half of #333 — deleting rows only
produces a freelist — and it is also load-bearing for the polyglot:
`#write_polyglot_copy` appends the lean ZIP tail directly onto the end of
the database image, which is sound only while the file is exactly
`page_count * page_size` with no trailing slack.

**How much smaller a stripped file is depends on how compressible the
attachments were, and can be zero.** What leaves is the *stored* size,
not the original: a highly compressible 40 KB text file occupies a few
hundred bytes in `sqlar`, and the `files`/`note_files` rows replacing it
are not free. So `Strip::Report` carries both numbers — `bytes` (what
left) and `raw_bytes` (what the handles still name) — and every surface
prints both. A single number would make a stripped export of media look
like it saved nothing, or of prose look like it saved everything.

### 4. Absence is a named state, derived from the schema, never a failed read

`Attachment::Presence` is `Present` or `Absent`, answered by
`Attachments::LIST_SQL` in SQL:

    files row, size_raw > 0, and no file_chunks  ->  absent

**That predicate is sound rather than merely plausible**, and the reason
is a decision made for a different purpose. `#add_chunked` writes `files`
+ N chunks + `note_files` inside one `WriteTransaction`, and its own
comment says why: "a half-written file (chunks with no `files` row, or a
`files` row with no chunks) is exactly the state `#open_bytes` could not
distinguish from a truncated file". The one shape that would have made
absence ambiguous is the shape that transaction exists to prevent — so
the only thing that can produce it is `Burl::Strip`.

`size_raw > 0` is a real exception rather than defensive padding:
`#chunk` of an empty slice returns no chunks, so a zero-byte tier-2 file
is a `files` row with no `file_chunks` and nothing missing from it. It is
unreachable from `#add` and reachable from `#add_chunked`, which is
public on purpose, and a spec holds it.

A stripped row's `size_stored` is also set to 0 so the row stays
self-consistent, and that is deliberately **not** what the predicate
tests: `size_stored` is a number somebody could write, and the chunks are
the bytes themselves.

**Named, not inferred.** Every surface asks the row, and none of them
learns about absence by trying to read a blob and failing. That is
0023's dormancy shape — present, described, not usable — and it is what
decides whether a stripped file reads as *light* or as *corrupt*.

### 5. The vocabulary is git-annex's and git-lfs's

Both have solved this exact problem for years: a pointer travels, the
bytes are fetched on demand, and the digest verifies the result without
trusting the source. Their words are **present**, **absent** and
**fetched**, and burl uses them rather than inventing `missing`,
`stripped` or `detached`. Somebody who has met either tool already knows
what burl is claiming, and `missing` in particular says something went
wrong when nothing did.

`Fetched` is deliberately **not** a member of the enum: a fetched file
*is* present, and the difference is a fact about how it arrived rather
than about the row. Whichever thing builds re-hydration owns that
distinction.

### 6. What each surface says

| surface | present | absent |
|---|---|---|
| the CONTEXT column | `outline.md (1.2 KB)` | `outline.md (1.2 KB absent)` |
| clicking the row | opens a temp copy | `"outline.md" is absent - this copy was exported without attachment bytes` |
| an inline `![](outline.png)` | the thumbnail | the alt text |
| `burl_attachment_list` | `"presence":"present"`, `"content_hash":null` | `"presence":"absent"`, `"content_hash":"<sha256>"` |
| `Attachments#open_bytes` | the bytes | raises `AbsentError`, carrying the hash |

Four things worth arguing:

- **The size stays, and `absent` goes after it.** The size is what the
  file still knows and what says how much fetching would cost, so a row
  that dropped it would say *less* about an absent attachment than about
  a present one. It goes at the end because `Footer.truncate` eats the
  tail of the filename and never the parenthesis, so the word survives
  every width the 170px column draws at.

  **Corrected 2026-09-05 (#335, filed as [#343](https://todo.sr.ht/~ninjapanzer/burl/343)).**
  That last sentence is wrong, and it is wrong about the one thing it
  was asserting. `Footer.truncate` eats the tail of the *whole string*,
  not of the filename, so a filename long enough pushes the state itself
  off the end: `outline.md (1.2 KB absent)` fits the column and
  `test-card.png (3.1 KB abse..` is what it draws for a name three
  characters longer. The layout decision stands — the size still belongs
  in the row, and after it — but the reason given for the *order* does
  not hold, and a long-named absent attachment drew a row
  indistinguishable from a present one. `stripped-image-absent` asserts
  it as it actually draws, so the fix fails that scenario rather than
  passing quietly. The claim was never measured; the render scenario §4's
  own vocabulary called for is what measured it.

  **Fixed 2026-09-05 ([#343](https://todo.sr.ht/~ninjapanzer/burl/343)).**
  The order was never the mechanism, and this is what a mechanism looks
  like: `Footer.truncate_keeping(prefix, elastic, suffix, …)` shortens
  one named part of a row and leaves the other two whole, and
  `App#attachment_label` fits the row with it before the column ever
  sees the string — the filename elastic, `(1.2 KB absent)` fixed. The
  row draws `test-c.. (3.1 KB absent)` now. `Footer.truncate` itself is
  unchanged: its other callers hand it a row that is *one thing*, where
  eating the tail is right, and the difference between the two is
  whether a row is a name or a name plus a fact about the name.

  What is sacrificed at a narrow width is therefore **the filename**,
  and the reason is §4's rather than a layout preference. A reader who
  has lost characters off a name recovers them by clicking the row —
  the footer message names the file in full — or from
  `burl_attachment_list`; a reader who has lost `absent` has no way to
  find out at all, short of clicking a row that looks like it does not
  need clicking. Below the width where even `.. (1.2 KB absent)` fits
  there is no arrangement that keeps the fixed parts whole, and the
  helper falls back to `.truncate` of the row, which is the old
  behaviour and the honest answer.
- **The footer message says why, not only what.** `"outline.md" is
  absent` alone reads as damage. The second clause turns it into a fact
  about how this copy was made and points at the file to open instead.
- **The inline-image path returns nil rather than raising**, and it is
  the case that most needed fixing: `#attachment_image_bytes` runs inside
  `#draw`, so an unguarded `open_bytes` would crash a stripped `.burl`
  sixty times a second on a note whose body mentions an image. Asked of
  the row, per §4, not caught off the read.

  **Amended 2026-09-05 (#335).** "Returns nil" was only half of it. Nil
  reached `TextureCache#decode` as a read that produced nothing, which
  is `ImageFailure::Unreadable`, whose label is **"file missing"** — so
  the body pane said the file was gone while the CONTEXT column said
  `absent` and the footer said this copy was exported without attachment
  bytes. §5 rules that word out by name. There is an
  `ImageFailure::Absent` now, labelled `absent`, and `#append_image`
  asks `Attachment#absent?` *before* the texture cache rather than after
  the read — which is §4's rule applied one level further up than §4
  thought to reach. The guard inside `#attachment_image_bytes` stays:
  what it prevents is the raise, and that is a different job from what
  the reader is told.
- **The MCP server emits `presence` always, not only when absent.** A
  field that appears only in the unusual case teaches a model that its
  absence means nothing rather than that it means present — and
  `burl_attachment_list` is the *only* way an assistant can see that a
  note has attachments at all, while nothing on that side can read an
  attachment's bytes. Without the field, a handle and a whole file are
  the same row, and the only tool that could tell them apart is
  `burl_attachment_delete`, which has no undo.

### 7. Dedup collapses, and the two cases where that loses something

`files.content_hash` is `UNIQUE`, so identical bytes collapse onto one
`files` row. Across notes that is the dedup tier 2 was designed for, and
each note keeps its own `note_files` row and its attachment.

**Across notes the name is lost** (corrected 2026-12-08, #418; this
section said "nothing is lost" and contradicted ADR-0038 §3).
`note_files` has no filename, so two notes that attached identical bytes
under different names both show the one name `files.name_hint` holds,
the first `sqlar` row's. ADR-0038 §3 says the same: re-hydration by
content hash cannot recover it. It is counted, never silent:
`Strip::Report#renamed`, printed beside `collapsed` (Paul, 2026-09-08,
#418 (a)). The per-note filename that keeps it is #418-b (plan 280), a
format step he scheduled for when #60 landed.

**Amended 2026-12-12 (#418-b, plan 280): across notes the name is now
kept.** Paul answered REVIEW 2402 on 2026-12-08: *"Ship #418-b as built:
each note keeps its own name"*. Format v44 adds `note_files.filename`,
and the strip writes each note's own name into its row, so two notes
that attached identical bytes under different names come out with both
names. `Strip::Report#renamed` stays as a guard: it counts a note that
reads back another name than the one it attached, and that count is now
0. The loss within one note, below, is unchanged, because the primary
key is still `(note_id, file_id, role)`.

**Within one note it is a real loss.** `note_files`' primary key is
`(note_id, file_id, role)`, so a note carrying byte-identical content
twice under two filenames ends up with one attachment. burl already has
that limitation in tier 2 — `#add_chunked` raises on exactly this key —
and this is the first place it can happen without somebody asking for it.

It is **counted, never silent**: `Strip::Report#collapsed` carries it and
every caller prints it. Not a refusal, because nothing is lost from the
source, which still has both rows, and refusing a whole export over a
duplicate file would be the worse failure.

### 8. Re-hydration is not built, and nothing here forecloses it

A stripped `.burl` knows every missing attachment's SHA-256, and #323's
`serve` is a transport between two machines that already authenticates.
The obvious next half is: a client with a light copy asks a host that
still has the bytes for a hash, verifies the answer against that hash,
and writes chunks under the existing `files` row. It needs to trust the
host for availability and for nothing else, which is the property a
content hash buys.

It is **not built**, and the reason is scope rather than doubt: #333 asks
for the export. What this decision owes the future is that the door stays
open, and three things keep it so — one absent shape rather than two
(§2), a state that is named rather than inferred (§4), and a word for
what re-hydration produces that is already agreed (§5, `fetched`).

Two things a re-hydration will have to decide and this ADR does not: what
`role` a re-hydrated `note_files` row carries when a peer holds several,
and whether the bytes go back to the tier they came from. Neither is
blocked by anything above.

**Built 2026-09-05 as [0038](0038-re-hydration-is-a-fetch-by-content-hash.md)
(#337), and both questions were answered by the same sentence being
false.** A re-hydration writes **no** `note_files` row — the rows are
already there, the strip preserved them, and filling chunks touches
`file_chunks` and two columns of `files` and nothing else — so there is
no row for a role to be chosen for, and a blob attached under several
roles is one fetch that presents all of them (0038 §2). And "whether"
was the wrong word for the second: §2's decision to give absence one
shape means a light copy **cannot tell** a promoted tier-1 handle from a
native tier-2 one, so the tier the bytes left from is not a fact it
holds. Tier 2 it is, and putting a small file back in `sqlar` would have
been a guess from its size that lost dedup and per-note filenames on the
way (0038 §3).

One thing this section did not think to list turned out to be the load
bearing one: **the handle is computable by a stranger.** §2 bought that
by minting it with a hash of the original bytes rather than by inventing
an identity, and it is what lets a client verify an answer without
trusting the host for anything but availability.

## Consequences

- **The desktop app has no way to make a stripped export yet.** The
  library call and the CLI verb exist; there is no *File > Export
  without attachments…* menu entry, which is the same sentence 0034 had
  to write about `serve` and true for the same reason: the backend
  surface and its guarantees land here, and the menu is separate work
  with its own questions (where the file goes, what the report says).
  The UI half that *did* land is the half a stripped file needs to be
  readable — the CONTEXT column, the click, the inline image.
- **A stripped `.burl` is a `.burl`.** It opens, it migrates, it renders,
  it serves over #323's transport, it drains, and it can be stripped
  again to no further effect. 0011's promise is unweakened: the file is
  still self-contained, it is simply self-contained about less.
- **`sqlite3 file.burl -A l` on a stripped file lists nothing**, which is
  the honest answer — there is no archive left. This is why §2 does not
  empty `data` in place.
- **The retention question 0034 raised gets a second edge.** A light copy
  is easier to carry around and therefore likelier to be carried for
  longer, and how long a file can be away and still drain back is still
  `Merkle#prune_checkpoints!`'s three tiers.
- **`Attachment#embedded?` and `#present?` are now two questions**, and
  they are easy to collapse into one by accident. `embedded?` asks which
  tier — a shortcut's bytes were never here. `present?` asks whether this
  file carries what its tier says it should. A stripped tier-2
  attachment is `embedded?` and not `present?`; a shortcut is `present?`
  and not `embedded?`. Both getters carry that paragraph.
- **A shortcut is `Present`.** Presence asks whether something was
  stripped, and a shortcut has nothing to strip. It is the one place the
  vocabulary reads slightly oddly, and the alternative — a third state,
  or a nilable presence — would put a nil check at every call site to
  express something `#embedded?` already says.

## Rejected alternatives

### `burl-backend export --without-attachments`

#333's own suggested spelling, and it is taken. `export` is
`export PATH NOTE [--depth]`, which writes a note subtree to stdout as
JSON — it exports *notes*, not a database. Overloading it would give one
verb two incompatible arities and two kinds of output, told apart only by
whether the second argument happened to name a note or a path that did
not exist yet. `snapshot` instead, on 0034's established word, and the
verb fills a real gap: there was previously no way to ask for a snapshot
from a command line at all, only over HTTP.

### A bare `--without-attachments` switch

`Burl::CLI`'s own rule is that every flag takes a value, argued in its
header: with bare switches in the mix, whether `--done --project=x` is
one flag or two depends on which kind `--done` happens to be. One rule
instead of two.

### Stripping in place, on the live database

Never proposed and worth refusing explicitly, because it is the obvious
"compact my file" feature one step further and the owner's phrasing
already ruled it out. It would delete somebody's only copy of bytes
nothing can fetch back, and there is no undo. The export writes a new
file; the original keeps everything.

### Recording absence in a new table or column

§2. A schema change and a migration in every existing `.burl`, to
describe a state that only ever exists in a file burl just wrote, when a
predicate over rows that are already there says the same thing and cannot
disagree with itself.

### An MCP tool that produces a stripped export

`burl_database_create` is precedent for a tool that writes a file it does
not bind to, so this would not breach 0015's reach rule. It is left out
on scope: nothing has asked for it, and #149's instinct — that the tool
surface should not grow verbs nobody needs — applies to a verb that
writes a file as much as to one that drains a copy. Not a ticket, per
CLAUDE.md's rule; documented here.

## More information

- Ticket: [#333](https://todo.sr.ht/~ninjapanzer/burl/333).
- [#60](https://todo.sr.ht/~ninjapanzer/burl/60) owns attachment identity
  in the merkle tree; §Context reads it against the current schema.
- [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
  owns publication-without-a-lineage and the shared-root rule this
  inherits.
- [0017](0017-atomic-publication-not-an-atomic-save.md) owns why a
  publication is not a copy of the live file.
- [0011](0011-sqlite-lean-tail-polyglot.md) owns the two embedded tiers
  and the recovery ladder §2 is careful not to break.
- [0023](0023-icons-are-shaders-the-burl-carries.md) is where "present,
  described, not usable" was first argued.

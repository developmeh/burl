# 0042. An attachment is hashed by its name and its bytes, never by its row

## Status

**Accepted — 2026-09-11.** Ticket
[#60](https://todo.sr.ht/~ninjapanzer/burl/60), inside the Merkle
correctness cluster.

**Paul ratified this on its cost rather than on its shape**, which is
why the cost is in [Consequences](#consequences) as a section rather
than a footnote: widening what a note's hash covers bumps the note tag
to `burl-note-v4`, and **every existing `.burl` rehashes once on first
open**. That happened before, for `burl-note-v2` → `v3` (#169). One
slower open, once, per file.

He also has the sentence that this makes an attachment difference
*visible* and moves no bytes, so that attachment sync is not read into
it later.

The measurements below are real and named; the format is what the
build implements.

## Context

`Merkle.serialize_note` hashes a note's `stable_id`, its parent's
`stable_id`, `sort_key`, `title`, `format`, `extension`, `icon`,
`rich_spans`, its block hashes and its children's hashes. **Attachments
are outside that list entirely.**

They are not merely absent from the field list. A grep for
`Merkle`, `touch!` or `ensure_hash` across
`backend/src/burl/attachments.cr` and `attachment.cr` returns **nothing
at all**, so attaching a file never reaches the tree in the first
place.

The consequence, once two devices are reconciled: two files whose only
difference is an attachment **compare as identical**. The difference
never travels, and it is never reported as a conflict either. Silent,
and in the direction that loses data rather than duplicating it.

The `icon` half of #60 landed with the `v2` → `v3` bump
(`merkle.cr:221`). This is the attachments half.

### Why this was deferred, and why the deferral has expired

#60 says the identity question is *"worth doing with #39 in view
rather than guessing now"*.

**[#39](https://todo.sr.ht/~ninjapanzer/burl/39) is RESOLVED
DUPLICATE.** It was split into #48 (stable identity), #45 (change
tracking) and others once ADR-0016 settled, and the reconciliation path
that actually shipped is `Import`'s publish-and-drain rather than the
live peer sync #39 described. So the thing #60 is waiting for does not
exist to be waited for.

That is what unblocks this, and it is the only reason the question is
being answered now rather than in 2026-08.

### The three attachment kinds, and they are genuinely different shapes

```sql
CREATE TABLE sqlar (
    name       TEXT PRIMARY KEY,
    note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    filename   TEXT NOT NULL,
    mime_type  TEXT,
    mode       INTEGER NOT NULL DEFAULT 33188,
    mtime      INTEGER NOT NULL DEFAULT (...),
    sz         INTEGER NOT NULL,
    data       BLOB NOT NULL,
    created_at TEXT NOT NULL DEFAULT (...),
    CHECK (name = 'notes/' || note_id || '/' || filename)
) STRICT;

CREATE TABLE files (
    id           INTEGER PRIMARY KEY,
    content_hash TEXT NOT NULL UNIQUE,
    name_hint    TEXT NOT NULL,
    mime         TEXT,
    ...
) STRICT;

CREATE TABLE note_files (
    note_id INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
    role    TEXT NOT NULL DEFAULT 'embedded',
    ...
    PRIMARY KEY (note_id, file_id, role)
) STRICT;
```

Tier one is a blob in a row, named by a filename unique within its
note. Tier two is content-addressed and deduplicated, bound to notes
through a join table, and carries a `role` rather than a name.

```sql
CREATE TABLE shortcuts (
    id            INTEGER PRIMARY KEY,
    note_id       INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    filename      TEXT NOT NULL,
    external_path TEXT NOT NULL,
    created_at    TEXT NOT NULL DEFAULT (...)
) STRICT;
```

Tier three stores no bytes at all: a filename and a path into the
user's own filesystem. **This ADR was first written without it**, from
the schema's storage tables, and `shortcuts` is not one — it stores
nothing. It was found by going to the code to match `Attachment::Kind`'s
own vocabulary rather than inventing names for the two tiers, and that
enum has **three** members. Measured the same way `mode` was: **13
shortcut rows across 13 files** on this machine, so they are in use and
not theoretical.

**Matching the codebase's words is what found the missing case.**
Writing from the schema alone did not, and would have shipped a format
that closed #60 for two kinds of three while its own ADR said the class
was closed.

## Decision drivers

- **A rowid is local.** #48 kept rowids deliberately local; `Note#stable_id`'s
  own comment records that two devices offline both create a note and
  both get 42. Anything that travels must not name one.
- **Told, not observed.** ADR-0040 §1 draws the line between what the
  app is *told* and what it *observes*. A hash over observations makes
  two copies of the same thing differ.
- **Deterministic order.** Two serialisations of one note must be one
  byte string, or the same note hashes two ways.
- **Do not invent an addressing scheme that already exists.**

## Considered options

1. **Hash the `sqlar.name` path.** Rejected: it is
   `notes/<rowid>/<filename>` by CHECK constraint, so it embeds the
   rowid, which is the one thing that cannot travel.
2. **Give attachments their own stable ids.** Rejected as reinventing
   what the schema already provides — see below.
3. **Hash `(filename, bytes)` for tier one, `(role, content_hash)` for
   tier two and `filename` alone for tier three**, all under the note
   that already carries a `stable_id`. **Chosen.**

## Decision outcome

**The note's own `stable_id` supplies the note half of an attachment's
identity, and the attachment supplies only what distinguishes it within
that note.** The rowid never enters the hash, because the rowid is only
the local spelling of the note half and the serialisation already
replaces it.

Concretely, `serialize_note` gains three counted lists after
`rich_spans`, each sorted so that two serialisations of one note are
one byte string:

**Tier one**, ordered by `filename`, each contributing:

- `filename` — already unique within a note, enforced by
  `CHECK (name = 'notes/' || note_id || '/' || filename)` with `name`
  as the primary key. **No new addressing scheme is needed**; the
  schema already guarantees exactly the uniqueness a within-note
  identity requires.
- `mime_type` — caller-supplied (`Attachments#add(..., mime : String? = nil)`),
  so it is *told* and belongs inside.
- a content hash of the bytes.

**Tier two**, ordered by `(content_hash, role)`, each contributing:

- `content_hash` — `files.content_hash` is already `UNIQUE` and is
  already the portable identity of those bytes. It is read, not
  recomputed.
- `role` — the third column of `note_files`' primary key, so
  `(file_id, role)` is what distinguishes two attachments of one file
  to one note.
- `mime` — `files.mime`, told for the same reason.


**Tier three**, `shortcuts`, ordered by `filename`, each contributing:

- `filename`, **and nothing else**. `external_path` is deliberately
  out.

### Why a shortcut is hashed by name only (Paul, 2026-09-11)

His rule: *"shortcuts that are outside the burls storage match in name
only but those that reference an internal attachment should match
exactly to match"*.

The criterion is **what the shortcut points at**, and for the kind that
exists today — a path into the user's own filesystem — the answer is
name only. Two copies whose shortcuts share a filename compare
**equal**, whatever each machine's path resolves to.

That reverses the recommendation this ADR's author brought, and his
reason is the better one: **a path is the part of a shortcut that is
about the machine rather than about the notebook.** `/home/me/doc.pdf`
and `/Users/me/doc.pdf` are one shortcut seen from two places, and a
format that called them different would manufacture a conflict on every
sync between a laptop and a desktop — the exact failure `mode` was
excluded to avoid, arriving through a field that looked authored.

So `external_path` is *told* and still excluded, which is the one place
this ADR departs from ADR-0040 §1's boundary being sufficient on its
own. Told is necessary and not sufficient; it must also be about the
document.

### The missing uniqueness constraint is fine, and here is why

`sqlar` enforces one filename per note through
`CHECK (name = 'notes/' || note_id || '/' || filename)` with `name` as
the primary key. **`shortcuts` enforces nothing of the kind** — two
rows with the same `note_id` and `filename` are legal.

Under name-only hashing that is harmless *because of the ordering*:
sorted by `filename`, two same-named shortcuts contribute two identical
entries, and both sides see two. The `(filename, external_path)` pair
this ADR's author was considering as an identity is no longer needed,
and the absent constraint is not an oversight to be corrected before
this can ship.

### The second half of the rule has no branch, deliberately

A shortcut that references an **internal** attachment must hash so that
it matches that attachment exactly — not its name, the thing.

**It is not expressible today, so nothing implements it.** `shortcuts`
carries `external_path TEXT NOT NULL` and no nullable internal
reference; `Attachments#add_shortcut(note_id, external_path, filename)`
is the only writer of that table in the whole shard; and
`Attachment::Kind::Shortcut`'s own comment says *"No blob: a bare
external path"*.

This differs from the two unreachable branches in `Merkle#body_mismatches`
(#445) and the difference is the reason there is no code here. Those
are unreachable *through burl* and perfectly reachable by a writer that
does not enforce foreign keys — which is the damage that instrument
exists to measure, so the branches were built and fixtured. An
internal-referencing shortcut is not in the schema at all, so no writer
can produce one and a branch for it would be code no fixture could
reach.

The rule is recorded here as the answer for the day that kind gains the
ability, so whoever adds it meets the decision rather than inventing
one.

### Where tier one's content hash comes from (schema v20)

The sentence above says *a content hash of the bytes* and, as first
written, **named a value without naming its source**. The source is
where the cost lives, and there was none: `sqlar` is
`name, note_id, filename, mime_type, mode, mtime, sz, data, created_at`
and nothing else. Tier two has had `files.content_hash TEXT NOT NULL
UNIQUE` all along.

Two sources were available and both are wrong:

- **Compute it on demand.** `sqlar.data` is deflate-compressed, so this
  decompresses on every note hash — and `Merkle#ensure_hash` runs on
  every note mutation. Measured in the wild: 144 attachments, mean
  315 KB, **largest 32 MiB**, 143 of 144 deflated. A 32 MiB decompress
  on every body edit of a note carrying that attachment is a
  regression with a number on it.
- **Hash the stored bytes.** Cheap, and it is the `mode` failure in
  different clothes: deflate output is not guaranteed identical across
  zlib versions or levels, so two devices holding the same file would
  hash differently. A false conflict built into the format, through a
  field that looks deterministic.

So **`sqlar` gains a `content_hash` column in schema v20**, computed at
add time from the *uncompressed* bytes with the same
`Digest::SHA256.hexdigest(bytes)` that already mints
`files.content_hash`.

**This makes the tiers symmetric**, and that is worth claiming rather
than noting: both now contribute a *stored* content hash, so the
asymmetry below is only about their identity halves and not about how
each gets its bytes' hash. A change that makes a documented asymmetry
smaller is better than one that merely works.

#### The backfill is eager, and the reason is not tidiness

Lazy — nullable column, computed on first access and stored — **defers
nothing here.** `Migrate.run` runs its schema steps and *then* the
note rehash in the same open, so the pass that needs every attachment
hash happens immediately after the step that would have left them
null. Lazy would pay the identical cost on the identical open, less
predictably, and would add a "not yet computed" state to a column the
format's correctness rests on.

**`file_chunks.size_raw` is the precedent that argues the other way,
and it does not apply.** That column is explicitly left NULL for every
pre-#398 row, on the stated grounds that a backfill is an `UPDATE`, an
`UPDATE` rewrites the whole row, and the whole row is a megabyte of
`data`. The reasoning is sound and the difference is what NULL *means*:
there it records "not measured" and a reader falls back to walking;
here a null hash is a note whose serialisation cannot be written at
all. There is no fallback, so the row rewrite is unavoidable the moment
the value is stored — and eager only decides *when*, not *whether*.

Measured: **45 MB of attachment bytes across 84 files** decompressed
once, against an alternative of 32 MiB per edit. The rebuild also
writes the *stored* blobs again, which is less than that -- two
different numbers, and this section names both rather than letting the
larger one stand for the write.
### The asymmetry that is left, and this is why

Since v20 both tiers contribute a **stored** content hash, minted the
same way, so the asymmetry is no longer about how either gets its
bytes hashed -- see the section above, which is what made that half of
it go away.

What remains is the identity halves, and they differ for a real
reason. Tier one's distinguishing fact within a note is its
**filename**; tier two has no
filename — `name_hint` is advisory — and its distinguishing facts are
**which bytes** and **in what role**. Forcing one shape onto both would
mean inventing a filename for tier two or ignoring `role`, and `role`
is in the primary key precisely because one file can be attached twice.

### What is excluded, and the measurement behind it

`sz`, `mtime` and `created_at` are **observed**, not told. ADR-0040 §1's
boundary: `mtime` and `created_at` are clocks, and two devices that add
the same file at different moments have not created different
attachments. `sz` is derivable from the bytes and adds nothing the
content hash does not already carry.

**`mode` is excluded, and it was measured rather than assumed.** Across
every `.burl` reachable on this machine:

| | |
|---|---|
| files scanned | 84 |
| files holding attachments | 16 |
| `sqlar` rows | 144 |
| distinct `mode` values | **1** (`33188`) |
| rows at a non-default mode | **0** |

And the code cannot produce another value: the only `INSERT INTO sqlar`
omits the column entirely, so every row takes the schema default.

So `mode` can differ only if something other than burl wrote the row,
and then it records that writer's umask rather than anything a person
chose. Including it would make two copies of the same attachment hash
differently — **a false conflict built into the format**, which is the
failure this ADR exists to avoid rather than to introduce.

If burl ever gains a way to *set* a mode, that makes it told, and this
section is the thing to revisit.

## Consequences

### Every existing `.burl` rehashes once, on first open

Widening what the hash covers means a new tag, `burl-note-v4`, and a
one-time rehash of every note in every file the next time it is opened.
**This is the cost of the change and it is the thing to weigh.**

It is not novel: `burl-note-v2` → `v3` did exactly this for `extension`
and `icon` (#169), and the machinery — the versioned tag, the
rehash-on-open step, `Migrate.live_tree_current?` guarding it — exists
and has been exercised. #439 has just made that guard actually look at
every note rather than sampling one, which is a precondition for
trusting a bump rather than an accident of timing.

What a person sees: one slower open, once, per file.


### And a schema step, whose backfill runs once

`sqlar` gains `content_hash` at v20, and the migration decompresses
every existing attachment once to fill it — **45 MB across 84 files**
on the machine this was measured on. The rebuild writes the *stored*
blobs again, which is a smaller number; both are named rather than
letting the larger stand for the write.

This is a second migration on a change whose cost was first stated as
one, and it is a separate line rather than folded into the one above
so that the record shows what grew. It is additive and routine: files
at an older `user_version` are migrated on open as a matter of course,
and the alternative it replaces is 32 MiB of decompression per edit.

Accepted by burl-41 on the author's behalf rather than returned to
Paul, on the grounds that it is the only correct implementation of a
principle he already ratified rather than a choice between options,
and reported to him as such.
### Two files differing only by an attachment stop comparing equal

Which is the point. It also means a drain will begin reporting
attachment differences it previously discarded silently, and
`Merkle::Diff.differing_fields` will need a word for them.

### Attachment writes must reach the tree

`Attachments#add` and its siblings currently touch no hash at all.
They will need to publish through the same seam every body mutator uses
since #412, or this ADR buys a format that is correct and a write path
that does not maintain it.

### It does not make attachments sync

Nothing here drains an attachment. It makes the difference *visible*,
which is the prerequisite. Actually moving the bytes is separate work
and is deliberately not decided here.


## How this document was wrong twice

Both misses were found by **writing the code against it**, not by
reading it back, and both were in sentences that read as settled:

1. It was written from the schema's *storage* tables, so it covered two
   attachment kinds of three. `shortcuts` stores nothing, so it is not
   a storage table, and `Attachment::Kind` — which has three members —
   is in the code. Going there to match its vocabulary rather than
   invent names is what found it.
2. *"A content hash of the bytes"* **named a value without naming its
   source**, and the source is where the cost lives. Tier one had no
   such column, and discovering that was the difference between a
   format that works and a 32 MiB decompress on every edit.

The generalisation, since one instance is an anecdote: **write an ADR
against the code, not against the schema.** A schema says what is
stored; it does not say what the application thinks it has, and the gap
between those two is exactly where a format decision goes wrong.
## More information

- Ticket [#60](https://todo.sr.ht/~ninjapanzer/burl/60) — the ticket,
  and its own amendment noting the icon half landed.
- [ADR-0016](0016-sync-stable-ids-and-content-blocks.md) — stable ids
  and content blocks, which this extends.
- [ADR-0040](0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md)
  §1 — the told-versus-observed boundary this uses to decide what is
  excluded.
- [ADR-0039](0039-a-parser-refuses-rather-than-guesses.md) — the
  refusal rule a `v4` parser meeting a `v3` object inherits.

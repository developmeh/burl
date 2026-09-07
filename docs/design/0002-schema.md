# Design: the note/link/attachment schema

Status: draft — 2026-08-08 (SQLite pass, ADR-0011)

This resolves the three open questions
[0001](0001-ui-overview.md) left for "before the schema lands": how tree
order is stored, how attachments are stored, and — concretely, not just in
principle — how symbolic links, tags, and "related items" collapse into one
mechanism. Runs on SQLite ([ADR-0011](../adr/0011-sqlite-lean-tail-polyglot.md),
which superseded the original PostgreSQL/PGlite plan). The DDL is
[`backend/db/schema.sql`](../../backend/db/schema.sql); example queries for
the traversal interface ADR 0006 calls for are
[`backend/db/queries.sql`](../../backend/db/queries.sql). Every statement in
both files has been run against stock `sqlite3` (nixpkgs#sqlite), not just
read — see "Verified, not assumed" below.

## Three tables, not one graph table

`notes`, `links`, `attachments`. Deliberately not one big "everything is a
node/edge" graph table — tree placement and loose relational links have
different invariants (one parent vs. many-to-many, ordered vs. unordered, no
cycles by construction vs. cycles are normal), and cramming both into one
edge table means every query needs a `WHERE kind = ...` to recover which
invariants apply. Keeping them separate lets the tree stay the cheap, simple,
common-case query it needs to be — see [0001](0001-ui-overview.md) §2:
"the tree is the product."

### `notes` — every node is both folder and note

    id            integer primary key
    parent_id     integer references notes(id), null = root item
    sort_key      text, fractional index ordering among siblings (was
                  real until #44 — see the addendum below)
    title         text
    body          text, markdown source (0001 §4: plain text/Markdown, not RTF)
    icon          text, null
    created_at, updated_at

No `type` or `kind` column distinguishing folder from note — that's the
entire point of myBase's tree ([0001](0001-ui-overview.md) §1: "every node
is both a folder and a note"). A tag is not a special kind of row either:
a tag is just a `notes` row, sitting wherever the user puts it in the tree
(presumably under some "Tags" note, but nothing enforces that), and it
becomes a tag *only* by being the target of a `links` row of kind `tag`. Same
for anything else the UI wants to treat as a category, saved search, or
template later — no schema change needed, because "special" notes are a role
they play via links, not a property they carry.

**Tree order**: adjacency (`parent_id`) plus a `sort_key`, per
[0001](0001-ui-overview.md)'s "obvious start." Moving a note is `UPDATE
... SET parent_id = ?, sort_key = ?` — no renumbering siblings. Inserting
between two siblings is `sort_key = (before + after) / 2`. This is `REAL`,
not the arbitrary-precision `numeric` the original Postgres draft used —
SQLite has no such type — so repeated midpoint inserts at the same spot
exhaust floating-point precision *sooner* than they would have under
Postgres. Same known fix as before (a periodic renumber-siblings pass), just
a shorter runway before it's needed; still not implemented, and still not
needed before real usage would hit it.

> **Superseded, 2026-08-15 (ticket #44, [ADR-0016](../adr/0016-sync-stable-ids-and-content-blocks.md)
> part 4).** `sort_key` is now `TEXT`: a base-62 fractional index with a
> six-character device suffix, ordered by plain `ORDER BY sort_key` under
> BINARY collation and written only by `Burl::SortKey`. The renumber pass
> this paragraph schedules **no longer exists to schedule** — a string can
> always spend one more character, so there is no precision to exhaust.
>
> The reason it changed is sync rather than precision. Two devices offline
> both computing `(before + after) / 2` for the same slot get the same
> real, or two with no rule saying which comes first, so sibling order
> never converges — and unlike a text conflict there is nothing sensible
> to show a person. The device suffix makes two such inserts distinct and
> deterministically ordered with nothing exchanged.

Not enforced at the database level: uniqueness of `(parent_id, sort_key)`,
for the same reason as the original Postgres design — a naive
`UNIQUE (parent_id, sort_key)` wouldn't catch collisions among root-level
notes (`parent_id IS NULL` is "distinct from itself" in SQLite too), and
fixing that is more machinery than a single-user app's sort-key collisions
(a UI cosmetic issue, not a correctness one) currently justify.

Not enforced at the database level either: that `parent_id` never forms a
cycle. Checking "is the proposed new parent a descendant of the note being
moved" is a five-line recursive CTE (`queries.sql`) that the move operation
runs before writing — application-level, same reasoning as above.

### `links` — the one relational mechanism

    src_id, dst_id   integer references notes(id)
    kind             text: 'ref' | 'tag' | 'symlink'
    created_at

This is where [0001](0001-ui-overview.md) §3's "Collapse" becomes concrete.
myBase had five separate mechanisms — explicit links, symbolic links,
labels, "related items," bookmarks (calendar links are deferred). Three of
those collapse into this one table, distinguished only by `kind`:

- **`ref`** — an explicit note-to-note link (myBase's `[Outline - Link info
  item]`). Backlinks are just `links` rows read from the other direction:
  "what links to X" is `WHERE dst_id = X AND kind = 'ref'`, no separate
  backlinks table or column to keep in sync.
- **`tag`** — `src_id` is the tagged note, `dst_id` is the tag-note. Listing
  a label's contents (myBase: click a label, see everything tagged with it)
  is the identical query shape to backlinks, just filtered to `kind = 'tag'`
  and read from the tag's side. This is the "labels modelled as links to
  tag-notes" from [0001](0001-ui-overview.md) §3 made literal.
- **`symlink`** — `src_id` is the note the symlink should *appear under*,
  `dst_id` is the real note. Rendering `src_id`'s children means: its real
  children (`notes` rows with `parent_id = src_id`) plus, for every `kind =
  'symlink'` row with that `src_id`, `dst_id` rendered as a virtual child —
  same note, same id, same content, no duplication, exactly what
  [0001](0001-ui-overview.md) describes.

`PRIMARY KEY (src_id, dst_id, kind)` — at most one edge of each kind between
any ordered pair. `CHECK (src_id <> dst_id)` — no self-links; self-tagging
and self-symlinking are both meaningless. An index on `(dst_id, kind)`
alongside the primary key's `(src_id, dst_id, kind)`, since backlinks and tag
membership both query from the `dst_id` side.

### `attachments` — two tiers by size, plus shortcuts

[0001](0001-ui-overview.md)'s open question — "streamed or read into
memory? myBase supported files over 2 GB... worth designing for" — has a
different answer under SQLite than it did under Postgres, where large
objects (`lo`) were the streaming primitive. SQLite has no large-object
type; a `BLOB` column is the only storage primitive, and it has a practical
ceiling around 1–2 GB per value. [ADR-0011](../adr/0011-sqlite-lean-tail-polyglot.md)
resolves this with two tiers, chosen by size at write time, both still
*inside* the database (no attachment ever lives outside the `.burl` file —
that would compromise the single-file property for exactly the users who
most need it):

**Tier 1 — small attachments (≤ threshold, e.g. 64 MiB): the `sqlar`
table.** One whole-file blob per attachment, deflate-compressed (falling
back to stored-as-is if compression doesn't help — `sz = length(data)`
signals that, same convention the CLI itself uses), in a table shaped
exactly like SQLite's own `sqlar` archive format: `name` (primary key,
`notes/<note_id>/<filename>` so two notes can share a filename), `mode`,
`mtime`, `sz`, `data`, plus burl's own `note_id`/`filename`/`mime_type`
columns alongside them. The payoff: `sqlite3 file.burl -A x` (the stock
shell's built-in archive extractor) recovers every small attachment with
*zero burl code* — verified against the actual `backend/db/schema.sql`
table, both for stored and for deflate-compressed blobs.

**Tier 2 — large attachments (> threshold): `files` + `file_chunks` +
`note_files`.** `files(id, content_hash, name_hint, mime, size_raw,
size_stored, codec)` holds one row per distinct file *content* (deduped by
hash, so the same attachment used on two notes is stored once);
`file_chunks(file_id, seq, data, size_raw)` holds deflate-compressed chunks,
removing the per-blob size ceiling and giving streaming I/O and random
access — `size_raw` here is what that one chunk inflates to, and it is what
makes the random access real rather than aspirational (ticket #398): the row
otherwise records only the *stored* length, so finding byte N meant
inflating every chunk in front of it. It is NULL on every row written before
v16, and nothing backfills it; `Attachments#chunk_start?` answers for a
`codec = 'stored'` file of that vintage off `length(data)` and walks a
`deflate` one;
`note_files(note_id, file_id, role)` is the many-to-many join, since a
deduped file can be attached under more than one note. A chunked file can't
be exposed through the `sqlar` view the way a tier-1 attachment can — stock
SQL has no blob-concat/inflate — so recovery for this tier needs the short
Python (`sqlite3` + `zlib`) snippet the lean tail's README documents; still
"tools everyone already has," just not zero-code.

Deleting a tier-1 row cleans itself up (`ON DELETE CASCADE` from
`notes.id`, and the blob lives in the row itself — nothing external to
leak). Tier 2 needs the same GC `lo_manage`-style trigger the original
Postgres design used for large objects, ported to SQLite: `files` rows are
shared, so they don't die with any single note. `note_files_gc_delete` and
`note_files_gc_update` (in `schema.sql`) delete a `files` row the moment no
`note_files` row references it any more, whether that reference disappeared
via a direct `DELETE FROM note_files` or via `notes`' own `ON DELETE
CASCADE` — verified both paths actually fire the trigger (see "Verified,
not assumed").

**`shortcuts`** — myBase's Alt-drag shortcuts: a bare `external_path`,
no blob at all, one row per note. Unaffected by the storage pivot; carried
over from the original design's `kind = 'shortcut'` case as its own table
instead of a third `attachments.kind` value, since it shares no columns
with either blob tier.

## Verified, not assumed

Repo culture: run everything you write. Specific things this schema pass
checked by executing SQL and Python against `backend/db/schema.sql`, not by
reading documentation:

- **`sqlar` must be a real `TABLE`, not a `VIEW`.** The stock shell's
  `.archive`/`-A` extractor rejects a same-shaped view outright
  ("database does not contain an 'sqlar' table") — found by trying it.
  Extra columns beyond the canonical `(name, mode, mtime, sz, data)` are
  ignored by the extractor and freely usable by burl, which is what makes
  storing `note_id`/`filename`/`mime_type` directly on the real `sqlar`
  table (rather than a view over a differently-named one) both possible and
  necessary.
- **`unixepoch()` is a trap for a "recoverable by any tool" format.** It
  needs SQLite 3.38+ (2022); Python's *bundled* `sqlite3` — one of the
  exact tools the recovery ladder is supposed to work with — was running
  3.37.2 while proving this out. `schema.sql` uses
  `strftime('%s', 'now')` instead, which has worked since SQLite's early
  history.
- **SQLite fires ordinary triggers on FK-cascade deletes.** The GC triggers
  above depend on this: deleting a `notes` row cascades to `note_files`
  (`ON DELETE CASCADE`), and that cascade still fires
  `note_files_gc_delete`, cleaning up an orphaned `files` row transitively.
  This was verified rather than assumed, since it's easy to confuse with
  the unrelated `recursive_triggers` pragma (which only guards a trigger
  re-entering the *same* table it fired on, not cross-table cascades).
- **FTS5 sync triggers, tree/graph recursive CTEs, the cycle check, and the
  full recovery path for both attachment tiers** (including a real
  deflate-compressed `sqlar` blob decompressed via the CLI's built-in
  `sqlar_uncompress()`, and a chunked file rebuilt purely from the
  documented Python `sqlite3`+`zlib` snippet) all round-tripped correctly
  against `backend/db/schema.sql` and `backend/db/queries.sql` as written.
- **The polyglot write rule** (`.burl` = SQLite database + derived ZIP
  tail; database growth clobbers an existing tail; regenerating means
  checkpoint WAL → truncate to the true page-count-derived size → append a
  fresh ZIP) is proven end to end, using only stock `sqlite3`/`unzip`, by
  [`backend/db/polyglot_proof.py`](../../backend/db/polyglot_proof.py) —
  run it, don't just read it.

## What this doesn't decide yet

- **Rendering markdown → HTML/PDF for export** — a `body` column of
  Markdown source, per [0001](0001-ui-overview.md) §4, but nothing here
  renders it. That's application code, not schema.
- **Full-text search** — settled this pass: `notes_fts`, an external-content
  FTS5 virtual table over `title`/`body`, kept in sync by insert/update/
  delete triggers (`schema.sql`). `queries.sql` has the find-as-you-type
  query (`MATCH`, ranked via `bm25()` with title weighted over body) and the
  substring-search variant (`LIKE`, the SQLite analogue of the old `~*`
  regex flag — a real regex needs the app to register a `REGEXP` scalar
  function, since SQLite ships none).
- **Migrations** — ~~`schema.sql` is applied directly for now. No
  migration tool picked~~. Closed by #48/#44: `Burl::Migrate` keys on
  `PRAGMA user_version` and runs from `Database.open`. `schema.sql` is
  still applied directly to *new* databases; the migration is what an
  existing file gets.
- ~~**The `sort_key` precision runway**~~ — gone with the REAL column;
  see the addendum above. A fractional index has no runway to run out.

# Design: the note/link/attachment schema

Status: draft — 2026-08-08

This resolves the three open questions
[0001](0001-ui-overview.md) left for "before the schema lands": how tree
order is stored, how attachments are stored, and — concretely, not just in
principle — how symbolic links, tags, and "related items" collapse into one
mechanism. Ships on PostgreSQL 18 ([ADR 0008](../adr/0008-ship-on-postgresql-18.md)).
The DDL is [`backend/db/schema.sql`](../../backend/db/schema.sql); example
queries for the traversal interface ADR 0006 calls for are
[`backend/db/queries.sql`](../../backend/db/queries.sql).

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

    id            bigint primary key
    parent_id     bigint references notes(id), null = root item
    sort_key      numeric, ordering among siblings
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

**Tree order**: adjacency (`parent_id`) plus a `numeric` `sort_key`, per
[0001](0001-ui-overview.md)'s "obvious start." Moving a note is `UPDATE
... SET parent_id = ?, sort_key = ?` — no renumbering siblings. Inserting
between two siblings is `sort_key = (before + after) / 2`; `numeric` doesn't
lose precision the way `float` would under repeated midpoint inserts, though
enough repeated inserts at the same spot will still grow the stored scale —
a periodic renumber-siblings pass is the known fix, not implemented yet
(nothing here needs it before real usage would).

Not enforced at the database level: uniqueness of `(parent_id, sort_key)`.
Postgres treats `NULL` as distinct-from-itself in unique constraints, so a
naive `UNIQUE (parent_id, sort_key)` wouldn't actually catch collisions among
root-level notes (`parent_id IS NULL` for all of them) — fixing that needs a
sentinel root row or a partial index per root, either of which is more
machinery than a single-user app's sort-key collisions (a UI cosmetic issue,
not a correctness one) currently justify. Revisit if it bites.

Not enforced at the database level either: that `parent_id` never forms a
cycle. Checking "is the proposed new parent a descendant of the note being
moved" is a five-line recursive CTE (`queries.sql`) that the move operation
runs before writing — application-level, same reasoning as above.

### `links` — the one relational mechanism

    src_id, dst_id   bigint references notes(id)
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

### `attachments` — embedded by default, shortcuts as the alternative

    id            bigint primary key
    note_id       bigint references notes(id)
    kind          text: 'embedded' | 'shortcut'
    filename, mime_type, byte_size
    content_oid   oid, set iff kind = 'embedded'
    external_path text, set iff kind = 'shortcut'
    created_at

[0001](0001-ui-overview.md)'s open question: "streamed from Postgres large
objects, or read into memory? myBase supported files over 2 GB... worth
designing for." Large objects (`lo`, accessed via `content_oid`) —
they're Postgres's actual streaming-blob facility (`lo_import`/`lo_open`/
`loread`/`lowrite`), not `bytea` (which is a single column value: the whole
attachment gets read into memory to touch any of it, and has a soft ceiling
well under myBase's 2 GB attachments). Large objects don't reference-count
or auto-delete when the row referencing them is deleted, so `schema.sql` has
a `BEFORE UPDATE OR DELETE` trigger that unlinks the old one, tying the large
object's lifecycle to the `attachments` row.

That trigger used to be the `lo` contrib module's `lo_manage()`. It is now
plpgsql, doing the same thing, because **PGlite cannot run contrib**: its
base image ships exactly one extension (plpgsql), and every contrib module
is a separate bundle whose `.so` is a WASM *side module* — loading one means
implementing Emscripten's dynamic linker in the host, which
[ADR-0009](../adr/0009-wasm-embedded-postgres.md) scoped out on the premise
of a single main module that never loads a side module. Large objects
themselves are core server functionality and are unaffected; verified by
inspecting the pinned `pglite.data` filesystem image (`lo_creat`,
`lo_unlink`, `loread`, `lowrite`, `pg_largeobject_metadata` all present;
`lo_manage` absent, along with every other contrib symbol).

The practical rule this sets for the whole schema: **no `CREATE EXTENSION`
beyond what `initdb` already installed.** Anything a contrib module would
have provided has to be written in plpgsql or SQL, or done in Crystal. Worth
remembering before reaching for `pg_trgm` for fuzzy search or `uuid-ossp`
for ids.

`kind = 'shortcut'` (myBase's `[Attachments - Add shortcuts]`, Alt-drag) is
just a filesystem path, no large object at all — `CHECK` enforces exactly
one of `content_oid`/`external_path` is set, matching the kind.

## What this doesn't decide yet

- **Rendering markdown → HTML/PDF for export** — a `body` column of
  Markdown source, per [0001](0001-ui-overview.md) §4, but nothing here
  renders it. That's application code, not schema.
- **Full-text search** — `notes.search_vector`, a generated `tsvector` over
  `title` (weight A) and `body` (weight B), GIN-indexed, is in
  `schema.sql`. `queries.sql` has the find-as-you-type query
  (`websearch_to_tsquery`, ranked) and the regex variant (`~*` — same query
  model, a flag, per [0001](0001-ui-overview.md) §3, not a separate
  facility).
- **Migrations** — `schema.sql` is applied directly for now. No migration
  tool picked; revisit once the schema needs to change under real data.

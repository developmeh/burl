-- burl schema: notes, links, attachments.
--
-- Design rationale: docs/design/0002-schema.md. Traversal query examples:
-- backend/db/queries.sql. Applied directly for now — no migration tool wired
-- up yet.
--
-- Runs on stock PostgreSQL and on PGlite (ADR-0009) alike, which is a real
-- constraint rather than a nicety: PGlite's base image ships exactly one
-- extension, plpgsql. Every contrib module — `lo` included — is a separately
-- downloaded bundle whose .so is a WASM *side module*, and loading one means
-- implementing Emscripten's dynamic linker in the host, which ADR-0009
-- explicitly scoped out. So: no CREATE EXTENSION beyond what initdb already
-- installed. Large objects themselves are core server functionality
-- (lo_creat/lo_unlink/loread/lowrite, pg_largeobject) and are unaffected.

CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ---------------------------------------------------------------- notes

-- Every node is both folder and note (docs/design/0001-ui-overview.md §1) —
-- no `kind`/`type` column distinguishing them. A tag or any other "special"
-- note is an ordinary row that plays a role via `links`, not a property it
-- carries.
CREATE TABLE notes (
    id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id     bigint REFERENCES notes(id) ON DELETE CASCADE,
    -- Ordering among siblings (rows sharing the same parent_id, including
    -- NULL). Insert between neighbours with (before + after) / 2. Not
    -- uniqueness-constrained — see docs/design/0002-schema.md.
    sort_key      numeric NOT NULL,
    title         text NOT NULL,
    -- Markdown source (docs/design/0001-ui-overview.md §4: plain
    -- text/Markdown to start, not RTF).
    body          text NOT NULL DEFAULT '',
    icon          text,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now(),
    search_vector tsvector GENERATED ALWAYS AS (
        setweight(to_tsvector('english', coalesce(title, '')), 'A') ||
        setweight(to_tsvector('english', coalesce(body, '')), 'B')
    ) STORED
);

CREATE INDEX notes_parent_id_idx ON notes (parent_id);
CREATE INDEX notes_search_vector_idx ON notes USING GIN (search_vector);

CREATE TRIGGER notes_set_updated_at
    BEFORE UPDATE ON notes
    FOR EACH ROW
    EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------- links

-- The one relational mechanism: explicit links, tags, and symbolic links
-- all collapse into this table, distinguished only by kind. See
-- docs/design/0002-schema.md for what src_id/dst_id mean per kind.
CREATE TABLE links (
    src_id     bigint NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    dst_id     bigint NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    kind       text NOT NULL CHECK (kind IN ('ref', 'tag', 'symlink')),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (src_id, dst_id, kind),
    CHECK (src_id <> dst_id)
);

-- Backlinks and tag membership both query from the dst_id side; the
-- primary key alone (leading on src_id) doesn't serve that.
CREATE INDEX links_dst_id_kind_idx ON links (dst_id, kind);

-- ----------------------------------------------------------- attachments

-- Embedded attachments use large objects (streamable, no practical size
-- ceiling — myBase supported files over 2 GB) rather than bytea (loads the
-- whole value into memory to touch any of it). Shortcuts are a bare
-- filesystem path, no large object.
CREATE TABLE attachments (
    id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    note_id       bigint NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    kind          text NOT NULL CHECK (kind IN ('embedded', 'shortcut')),
    filename      text NOT NULL,
    mime_type     text,
    byte_size     bigint,
    content_oid   oid,
    external_path text,
    created_at    timestamptz NOT NULL DEFAULT now(),
    CHECK (
        (kind = 'embedded' AND content_oid IS NOT NULL AND external_path IS NULL) OR
        (kind = 'shortcut' AND external_path IS NOT NULL AND content_oid IS NULL)
    )
);

CREATE INDEX attachments_note_id_idx ON attachments (note_id);

-- Ties each large object's lifecycle to attachments.content_oid: deleting
-- or updating the row (to a different oid) also deletes the orphaned large
-- object, instead of leaking it in pg_largeobject forever.
--
-- This is contrib `lo`'s lo_manage() trigger reimplemented in plpgsql, for
-- the reason given at the top of this file: `lo` is not available to us on
-- PGlite. Deliberately the same semantics — unlink the *old* oid on DELETE,
-- and on UPDATE only when the column actually changed — with one deviation:
-- lo_manage() raises if the large object is already gone, which would make a
-- half-cleaned-up row impossible to delete. Missing is treated as
-- already-done instead.
CREATE OR REPLACE FUNCTION attachments_unlink_content() RETURNS trigger AS $$
BEGIN
    IF OLD.content_oid IS NOT NULL
       AND (TG_OP = 'DELETE' OR OLD.content_oid IS DISTINCT FROM NEW.content_oid)
       AND EXISTS (SELECT 1 FROM pg_largeobject_metadata WHERE oid = OLD.content_oid)
    THEN
        PERFORM lo_unlink(OLD.content_oid);
    END IF;
    RETURN CASE TG_OP WHEN 'DELETE' THEN OLD ELSE NEW END;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER attachments_content_oid_cleanup
    BEFORE UPDATE OR DELETE ON attachments
    FOR EACH ROW
    EXECUTE FUNCTION attachments_unlink_content();

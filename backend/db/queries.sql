-- Example queries for the traversal interface ADR-0006 calls for
-- (Notes.reachable, Notes.backlinks, ...). Reference for the eventual
-- Crystal data layer, not wired up as views/functions here -- see
-- docs/design/0002-schema.md. SQLite dialect (ADR-0011).
--
-- Named parameters (:id, :depth, ...) throughout, not positional ?NNN --
-- SQLite itself (not the Crystal driver) is what parses `:name` and
-- assigns one bind slot per *distinct* name, repeats included, which is
-- what these queries need (the equivalent of Postgres's repeatable $1).
-- crystal-db/crystal-sqlite3 only bind positionally (args[0] -> slot 1,
-- args[1] -> slot 2, ...), so the Crystal caller passes exactly one value
-- per distinct name, in the order each name *first* appears in the SQL
-- text -- not one value per occurrence. Verified against the actual
-- driver, not assumed; see `backend/src/burl/notes.cr`.

-- ---------------------------------------------------- tree: subtree/depth

-- Descendants of a note, within a depth bound. Tree structure can't cycle
-- by construction (application-enforced, see below), so UNION ALL is safe
-- and faster than the UNION the links-graph queries need (ADR-0006).
WITH RECURSIVE subtree(id, depth) AS (
    SELECT id, 0 FROM notes WHERE id = :id
    UNION ALL
    SELECT n.id, s.depth + 1
    FROM notes n
    JOIN subtree s ON n.parent_id = s.id
    WHERE s.depth < :depth
)
SELECT n.*
FROM subtree s
JOIN notes n ON n.id = s.id
WHERE s.id <> :id
ORDER BY s.depth, n.sort_key;

-- ------------------------------------------------- tree: ancestors (breadcrumbs)

WITH RECURSIVE ancestors(id, parent_id, depth) AS (
    SELECT id, parent_id, 0 FROM notes WHERE id = :id
    UNION ALL
    SELECT n.id, n.parent_id, a.depth + 1
    FROM notes n
    JOIN ancestors a ON n.id = a.parent_id
)
SELECT n.*
FROM ancestors a
JOIN notes n ON n.id = a.id
ORDER BY a.depth DESC;

-- --------------------------------------- tree: cycle check before re-parenting

-- Run before UPDATE notes SET parent_id = :new_parent WHERE id = :id. If
-- this returns 1, reject the move -- :new_parent is :id or one of its own
-- descendants. (SQLite has no boolean type; EXISTS yields integer 0/1,
-- used identically to Postgres's boolean here.)
WITH RECURSIVE descendants(id) AS (
    SELECT id FROM notes WHERE id = :id
    UNION ALL
    SELECT n.id FROM notes n JOIN descendants d ON n.parent_id = d.id
)
SELECT EXISTS (SELECT 1 FROM descendants WHERE id = :new_parent);

-- ------------------------------------------------------------- Notes.reachable

-- Notes reachable from :id via 'ref' links, within :depth hops. UNION (not
-- UNION ALL): the links graph is not a tree and cycles are normal
-- (ADR-0006).
WITH RECURSIVE reachable(id, depth) AS (
    SELECT :id, 0
    UNION
    SELECT l.dst_id, r.depth + 1
    FROM reachable r
    JOIN links l ON l.src_id = r.id AND l.kind = 'ref'
    WHERE r.depth < :depth
)
SELECT DISTINCT n.*
FROM reachable r
JOIN notes n ON n.id = r.id
WHERE r.id <> :id;

-- ------------------------------------------------------------- Notes.backlinks

-- Notes with an explicit 'ref' link pointing at :id.
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.src_id
WHERE l.dst_id = :id AND l.kind = 'ref'
ORDER BY n.title;

-- --------------------------------------------------------- tag membership

-- Notes tagged with the tag-note :id (myBase: click a label, list its
-- contents).
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.src_id
WHERE l.dst_id = :id AND l.kind = 'tag'
ORDER BY n.title;

-- ------------------------------------------------------- symlink children

-- Virtual children of :id via symlink -- combine with a plain
-- `WHERE parent_id = :id` query for the real children to get the full
-- rendered child list (docs/design/0002-schema.md).
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.dst_id
WHERE l.src_id = :id AND l.kind = 'symlink';

-- ---------------------------------------------------------------- search

-- Find-as-you-type, ranked. FTS5's MATCH already parses quoted phrases and
-- its own `NOT`/`AND`/`OR`/`NEAR` operators; unlike websearch_to_tsquery it
-- does not treat a leading "-" as exclusion on its own, so the app layer
-- should rewrite a leading "-token" to "NOT token" before binding :query if
-- it wants that natural-query UX (docs/design/0001-ui-overview.md SS3).
--
-- bm25()'s weight arguments bias which column matters more for ranking --
-- title weighted above body mirrors the old setweight('A')/setweight('B').
-- Lower (more negative) bm25 scores are better matches, same as before.
SELECT n.id, n.title, bm25(notes_fts, 2.0, 1.0) AS rank
FROM notes_fts
JOIN notes n ON n.id = notes_fts.rowid
WHERE notes_fts MATCH :query
ORDER BY rank
LIMIT 20;

-- Regex search: a flag on the same query model, not a separate facility
-- (docs/design/0001-ui-overview.md SS3). SQLite has no built-in regex
-- operator (Postgres's ~*), so the default here is a case-insensitive
-- substring match via LIKE (SQLite's LIKE is case-insensitive for ASCII by
-- default):
SELECT id, title
FROM notes
WHERE title LIKE '%' || :query || '%' ESCAPE '\'
   OR body LIKE '%' || :query || '%' ESCAPE '\'
ORDER BY title
LIMIT 20;

-- For *real* regex: SQLite calls a `regexp` scalar function for the `REGEXP`
-- operator but ships no implementation itself -- crystal-sqlite3 already
-- registers one (backed by Crystal's own `Regex`) on every connection it
-- opens, verified against the actual driver, so no extra app-level setup
-- is needed here despite what an earlier draft of this comment said:
--
-- SELECT id, title FROM notes WHERE title REGEXP :query OR body REGEXP :query
-- ORDER BY title LIMIT 20;

-- ------------------------------------------------------------ attachments

-- The three storage shapes schema.sql defines (tier-1 `sqlar`, tier-2
-- `files`/`file_chunks`/`note_files`, and `shortcuts`), as
-- `backend/src/burl/attachments.cr` transcribes them. Which shape a given
-- file lands in is a decision, not a query -- see that file for it.

-- ---- Attachments.list: every attachment of one note, all three shapes

-- UNION ALL rather than three queries the caller concatenates: the order
-- has to be across the whole list, not within each tier, and the shared
-- column list (kind, note_id, filename, mime, size, created_at, file_id,
-- shortcut_id, external_path) is what lets one row reader handle all
-- three. The literal NULLs stand in for the columns a given table does
-- not have -- `shortcuts` records no size, `sqlar` has no file id.
--
-- Tier 2's filename is `files.name_hint`, which is per *file*: content-hash
-- dedup means two notes attaching identical bytes share one `files` row,
-- and `note_files` carries only `role`. A per-note tier-2 filename would
-- be a schema change.
--
-- :note_id appears three times and binds once -- see the note at the top
-- of this file.
SELECT 'sqlar' AS kind, note_id, filename, mime_type AS mime, sz AS size,
       created_at, NULL AS file_id, NULL AS shortcut_id, NULL AS external_path
FROM sqlar WHERE note_id = :note_id
UNION ALL
SELECT 'chunked', nf.note_id, nf.filename, f.mime, f.size_raw,
       nf.created_at, f.id, NULL, NULL
FROM note_files nf JOIN files f ON f.id = nf.file_id
WHERE nf.note_id = :note_id
UNION ALL
SELECT 'shortcut', note_id, filename, NULL, NULL,
       created_at, NULL, id, external_path
FROM shortcuts WHERE note_id = :note_id
ORDER BY filename;

-- ---- tier 1: one whole-file blob in sqlar (<= 64 MiB)

-- :name is 'notes/' || :note_id || '/' || :filename, which schema.sql's own
-- CHECK enforces -- it is stored rather than computed so it can be the
-- primary key the stock `sqlite3 -A x` extractor needs. :sz is the
-- *original* size and :data is the zlib-compressed (RFC 1950, not raw
-- DEFLATE) form, unless compressing made it larger, in which case the raw
-- bytes go in and sz = length(data). `mode`/`mtime` are left to their
-- schema defaults.
INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data)
VALUES (:name, :note_id, :filename, :mime_type, :sz, :data);

-- Reading one back: `length(data) = sz` is sqlar's own "stored, not
-- compressed" marker (exactly what sqlar_uncompress() tests), so the
-- caller inflates only when they differ.
SELECT sz, data FROM sqlar WHERE name = :name;

DELETE FROM sqlar WHERE name = :name;

-- ---- tier 2: chunked, content-hash deduped (> 64 MiB)

-- The whole write below is one transaction: a half-written file (chunks
-- with no `files` row, or the reverse) is indistinguishable from a
-- truncated one on read.

-- Dedup, for real: an existing row here means nothing gets re-stored, only
-- a new `note_files` row referencing it. :content_hash is the lowercase
-- hex SHA-256 of the *raw* bytes.
SELECT id, name_hint, mime, size_raw FROM files WHERE content_hash = :content_hash;

-- :codec is 'deflate' when compressing the chunks helped in total and
-- 'stored' when it did not -- one value for the whole file, because that
-- is what the column is. Every chunk is separately zlib-wrapped so a
-- reader can inflate chunk N alone (ADR-0011's random-access argument for
-- chunking), and so the ADR's documented Python recovery snippet is a
-- plain zlib.decompress() per row.
INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
VALUES (:content_hash, :name_hint, :mime, :size_raw, :size_stored, :codec)
RETURNING id;

-- `:size_raw` here is the **chunk's** original length, not the file's --
-- the thing that makes "inflate chunk N alone" above an arithmetic
-- question rather than a walk (ticket #398). It is written for both
-- codecs, including `stored`, where it merely repeats `length(data)`: a
-- reader that had to know the codec before it could trust the column
-- would be one branch away from the bug the column exists to remove.
INSERT INTO file_chunks (file_id, seq, data, size_raw)
VALUES (:file_id, :seq, :data, :size_raw);

INSERT INTO note_files (note_id, file_id, filename) VALUES (:note_id, :file_id, :filename);

-- Reading one back: the caller inflates each chunk when codec = 'deflate'
-- and concatenates in `seq` order.
SELECT codec, size_raw FROM files WHERE id = :id;
SELECT data FROM file_chunks WHERE file_id = :file_id ORDER BY seq;

-- The offset map, for a caller that wants byte N without reading the N-1
-- chunks before it (#398). **Must run off `file_chunks_map_idx` as a
-- covering index** -- schema.sql's comment on that index carries the
-- measurement, and the short version is that reading `size_raw` off the
-- table walks the overflow chain of the megabyte in front of it, which
-- is the cost the map exists to avoid.
SELECT seq, size_raw FROM file_chunks WHERE file_id = :file_id ORDER BY seq;

-- And the same map for a file written before that column existed, which
-- is answerable only when `files.codec` is 'stored': the stored length
-- is then the original length. Deliberately a *second* query rather than
-- a COALESCE over the first -- naming `data` in that one would make the
-- planner visit the row and cost every reader the chain walk above, for
-- a branch almost no read takes. A blob's length lives in the record
-- header, so this one does not walk it either.
SELECT seq, length(data) FROM file_chunks WHERE file_id = :file_id ORDER BY seq;

-- Detaching is a `note_files` delete and nothing else. schema.sql's
-- `note_files_gc_delete` trigger drops the `files` row (and its chunks, by
-- ON DELETE CASCADE) if and only if that was the last reference; deleting
-- `files` here instead would either race that trigger or destroy a blob
-- another note still uses.
DELETE FROM note_files WHERE note_id = :note_id AND file_id = :file_id;

-- ---- shortcuts: a path, and nothing copied

INSERT INTO shortcuts (note_id, filename, external_path)
VALUES (:note_id, :filename, :external_path);

DELETE FROM shortcuts WHERE id = :id;

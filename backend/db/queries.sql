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

-- Example queries for the traversal interface ADR-0006 calls for
-- (Notes.reachable, Notes.backlinks, ...). Reference for the eventual
-- Crystal data layer, not wired up as views/functions here — see
-- docs/design/0002-schema.md.
--
-- $1/$2 placeholders throughout; run with psql -v or substitute directly.

-- ---------------------------------------------------- tree: subtree/depth

-- Descendants of a note, within a depth bound. Tree structure can't cycle
-- by construction (application-enforced, see below), so UNION ALL is safe
-- and faster than the UNION the links-graph queries need (ADR-0006).
WITH RECURSIVE subtree(id, depth) AS (
    SELECT id, 0 FROM notes WHERE id = $1
    UNION ALL
    SELECT n.id, s.depth + 1
    FROM notes n
    JOIN subtree s ON n.parent_id = s.id
    WHERE s.depth < $2
)
SELECT n.*
FROM subtree s
JOIN notes n ON n.id = s.id
WHERE s.id <> $1
ORDER BY s.depth, n.sort_key;

-- ------------------------------------------------- tree: ancestors (breadcrumbs)

WITH RECURSIVE ancestors(id, parent_id, depth) AS (
    SELECT id, parent_id, 0 FROM notes WHERE id = $1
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

-- Run before UPDATE notes SET parent_id = $2 WHERE id = $1. If this
-- returns true, reject the move — $2 is $1 or one of its own descendants.
WITH RECURSIVE descendants(id) AS (
    SELECT id FROM notes WHERE id = $1
    UNION ALL
    SELECT n.id FROM notes n JOIN descendants d ON n.parent_id = d.id
)
SELECT EXISTS (SELECT 1 FROM descendants WHERE id = $2);

-- ------------------------------------------------------------- Notes.reachable

-- Notes reachable from $1 via 'ref' links, within $2 hops. UNION (not
-- UNION ALL): the links graph is not a tree and cycles are normal
-- (ADR-0006).
WITH RECURSIVE reachable(id, depth) AS (
    SELECT $1::bigint, 0
    UNION
    SELECT l.dst_id, r.depth + 1
    FROM reachable r
    JOIN links l ON l.src_id = r.id AND l.kind = 'ref'
    WHERE r.depth < $2
)
SELECT DISTINCT n.*
FROM reachable r
JOIN notes n ON n.id = r.id
WHERE r.id <> $1;

-- ------------------------------------------------------------- Notes.backlinks

-- Notes with an explicit 'ref' link pointing at $1.
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.src_id
WHERE l.dst_id = $1 AND l.kind = 'ref'
ORDER BY n.title;

-- --------------------------------------------------------- tag membership

-- Notes tagged with the tag-note $1 (myBase: click a label, list its
-- contents).
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.src_id
WHERE l.dst_id = $1 AND l.kind = 'tag'
ORDER BY n.title;

-- ------------------------------------------------------- symlink children

-- Virtual children of $1 via symlink — combine with a plain
-- `WHERE parent_id = $1` query for the real children to get the full
-- rendered child list (docs/design/0002-schema.md).
SELECT n.*
FROM links l
JOIN notes n ON n.id = l.dst_id
WHERE l.src_id = $1 AND l.kind = 'symlink';

-- ---------------------------------------------------------------- search

-- Find-as-you-type: natural query syntax (quoted phrases, - to exclude),
-- ranked.
SELECT id, title, ts_rank(search_vector, websearch_to_tsquery('english', $1)) AS rank
FROM notes
WHERE search_vector @@ websearch_to_tsquery('english', $1)
ORDER BY rank DESC
LIMIT 20;

-- Regex search: a flag on the same query model, not a separate facility
-- (docs/design/0001-ui-overview.md §3).
SELECT id, title
FROM notes
WHERE title ~* $1 OR body ~* $1
ORDER BY title
LIMIT 20;

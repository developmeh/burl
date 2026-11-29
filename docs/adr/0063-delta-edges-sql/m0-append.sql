-- Step 0: the edge rows one append to note 1357 writes today. Run on the
-- copy itself:
--   sqlite3 copy.burl ".read m0-append.sql"
-- An append gives note 1357 a new object, and each ancestor a new object
-- because one child hash changed, and the root a new one. Each new
-- object stores its whole list, so the rows written are each list's
-- length today.
.headers on
.mode column
WITH RECURSIVE anc(id, depth) AS (
  SELECT 1357, 0
  UNION ALL
  SELECT n.parent_id, a.depth + 1 FROM notes n JOIN anc a ON n.id = a.id WHERE n.parent_id IS NOT NULL)
SELECT a.depth, a.id, n.title,
       (SELECT count(*) FROM blocks b WHERE b.note_id = a.id) AS lines,
       (SELECT count(*) FROM notes c WHERE c.parent_id = a.id) AS children,
       (SELECT count(*) FROM object_edges e WHERE e.parent_hash = h.hash) AS edges
  FROM anc a JOIN notes n ON n.id = a.id JOIN note_hashes h ON h.note_id = a.id
 ORDER BY a.depth;
SELECT 'root' AS what, count(*) AS edges FROM object_edges
 WHERE parent_hash = (SELECT hash FROM merkle_roots WHERE name = 'live');
SELECT 'bytes per edge row' AS what,
       (SELECT sum(pgsize) FROM dbstat WHERE name = 'object_edges') * 1.0 / (SELECT count(*) FROM object_edges) AS value;
-- The live tree's own edges, for the floor.
WITH RECURSIVE reach(h) AS (
  SELECT hash FROM merkle_roots WHERE kind = 'live'
  UNION SELECT e.child_hash FROM object_edges e JOIN reach r ON e.parent_hash = r.h)
SELECT 'edges under the live root' AS what, count(*) AS value
  FROM object_edges WHERE parent_hash IN (SELECT h FROM reach);

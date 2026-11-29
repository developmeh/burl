-- Step 1: the version chains, on a scratch database with the copy
-- attached as `c`. Nothing in `c` is written.
--
--   sqlite3 an.db "attach 'copy.burl' as c" ".read m1-chains.sql"
--
-- oid   objects.rowid of the parent object (insertion order; VACUUM keeps it)
-- ident which note it is a version of: the stable_id, the second netstring of
--       a note body ("12:burl-note-v7,32:<id>,..."); 'root' for every root;
--       guidance and annotations objects have no identity in their body and
--       are keyed by their own hash, so each is its own chain of one
--       (they are 47 objects; see the counts this prints)
-- k     position in the chain, 0-based, in oid order
PRAGMA temp_store = MEMORY;
DROP TABLE IF EXISTS oidmap;
CREATE TABLE oidmap (hash BLOB PRIMARY KEY, oid INTEGER NOT NULL) WITHOUT ROWID;
INSERT INTO oidmap SELECT hash, rowid FROM c.objects;

DROP TABLE IF EXISTS ver;
CREATE TABLE ver (oid INTEGER PRIMARY KEY, kind TEXT, ident TEXT, n INTEGER, k INTEGER, prev INTEGER);
INSERT INTO ver (oid, kind, ident, n)
SELECT o.rowid, o.kind,
       CASE o.kind
         WHEN 'note' THEN substr(o.body, instr(o.body, ',32:') + 4, 32)
         WHEN 'root' THEN 'root'
         ELSE hex(o.hash) END,
       (SELECT count(*) FROM c.object_edges e WHERE e.parent_hash = o.hash)
  FROM c.objects o
 WHERE EXISTS (SELECT 1 FROM c.object_edges e WHERE e.parent_hash = o.hash);

UPDATE ver SET k = x.k, prev = x.prev
  FROM (SELECT oid, row_number() OVER w - 1 AS k, lag(oid) OVER w AS prev
          FROM ver WINDOW w AS (PARTITION BY ident ORDER BY oid)) x
 WHERE ver.oid = x.oid;

-- Every edge, integer-keyed (lever 6's shape).
DROP TABLE IF EXISTS e;
CREATE TABLE e (p INTEGER, seq INTEGER, ch INTEGER, PRIMARY KEY (p, seq)) WITHOUT ROWID;
INSERT INTO e SELECT mp.oid, oe.seq, mc.oid
  FROM c.object_edges oe
  JOIN oidmap mp ON mp.hash = oe.parent_hash
  JOIN oidmap mc ON mc.hash = oe.child_hash;
CREATE INDEX e_ch ON e (p, ch);

SELECT 'edges mapped', (SELECT count(*) FROM e), 'of', (SELECT count(*) FROM c.object_edges);
SELECT 'versions by kind'; SELECT kind, count(*), count(DISTINCT ident), sum(n) FROM ver GROUP BY kind;

CREATE INDEX ver_ik ON ver (ident, k);

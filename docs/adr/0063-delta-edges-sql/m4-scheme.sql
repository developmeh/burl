-- Step 4: one keyframe scheme, materialised so dbstat can weigh it.
-- Run in a fresh database with the scratch tables attached as `a` and
-- the copy as `c`; @N@ and @MODE@ are substituted by the caller:
--   MODE chain: a version is a delta against the version it replaced
--   MODE star:  a version is a delta against its chain's last keyframe
-- A version is a keyframe (its full list) when k % N = 0.
PRAGMA temp_store = MEMORY;
CREATE TEMP TABLE pairs (v INTEGER PRIMARY KEY, b INTEGER NOT NULL);
INSERT INTO pairs
SELECT v.oid,
       CASE '@MODE@' WHEN 'chain' THEN v.prev
            ELSE (SELECT kf.oid FROM a.ver kf WHERE kf.ident = v.ident AND kf.k = v.k - v.k % @N@) END
  FROM a.ver v WHERE v.k % @N@ <> 0;

-- m3 reads `e`, which resolves to a.e and its (p, ch) index.
.read m3-ops.sql

-- Integer-keyed (lever 6's shape) and BLOB-keyed (today's key shape).
CREATE TABLE full_i (p INTEGER, seq INTEGER, ch INTEGER, PRIMARY KEY (p, seq)) WITHOUT ROWID;
INSERT INTO full_i SELECT e.* FROM a.e e JOIN a.ver v ON v.oid = e.p WHERE v.k % @N@ = 0;
CREATE TABLE base_i (p INTEGER PRIMARY KEY, b INTEGER NOT NULL);
INSERT INTO base_i SELECT v, b FROM pairs;
CREATE TABLE ops_i (p INTEGER, i INTEGER, a INTEGER, len INTEGER, PRIMARY KEY (p, i)) WITHOUT ROWID;
INSERT INTO ops_i SELECT * FROM ops;

-- BLOB-keyed, in the layout ADR-0063 proposes: `object_edges` keeps
-- today's shape and holds a keyframe's whole list (the rows it holds
-- today), a delta's ADD ops at their op index, and a delta's base at
-- seq -1; `edge_copies` holds a delta's COPY ops at their op index.
CREATE TABLE object_edges (parent_hash BLOB, seq INTEGER, child_hash BLOB, PRIMARY KEY (parent_hash, seq)) WITHOUT ROWID;
INSERT INTO object_edges SELECT oe.* FROM c.object_edges oe JOIN c.objects o ON o.hash = oe.parent_hash
  JOIN a.ver v ON v.oid = o.rowid WHERE v.k % @N@ = 0;
INSERT INTO object_edges SELECT pv.hash, -1, pb.hash
  FROM pairs JOIN c.objects pv ON pv.rowid = pairs.v JOIN c.objects pb ON pb.rowid = pairs.b;
INSERT INTO object_edges SELECT pv.hash, ops.i, ch.hash
  FROM ops JOIN c.objects pv ON pv.rowid = ops.v JOIN c.objects ch ON ch.rowid = ops.a WHERE ops.len IS NULL;
CREATE TABLE edge_copies (parent_hash BLOB, seq INTEGER, base_seq INTEGER, len INTEGER, PRIMARY KEY (parent_hash, seq)) WITHOUT ROWID;
INSERT INTO edge_copies SELECT pv.hash, ops.i, ops.a, ops.len
  FROM ops JOIN c.objects pv ON pv.rowid = ops.v WHERE ops.len IS NOT NULL;

-- Weigh packed b-trees, as a compacted file stores them.
VACUUM;

-- Read cost of every version: rows read from storage, and how many lists
-- are materialised on the way (the chain's length).
CREATE TEMP TABLE opsper AS SELECT v, count(*) AS n FROM ops GROUP BY v;
CREATE TEMP TABLE readcost AS
SELECT v.oid, v.ident, v.n AS list_len,
       (SELECT kf.n FROM a.ver kf WHERE kf.ident = v.ident AND kf.k = v.k - v.k % @N@)
       + CASE '@MODE@'
           WHEN 'chain' THEN (SELECT coalesce(sum(o.n), 0) FROM a.ver w JOIN opsper o ON o.v = w.oid
                               WHERE w.ident = v.ident AND w.k > v.k - v.k % @N@ AND w.k <= v.k)
           ELSE coalesce((SELECT o.n FROM opsper o WHERE o.v = v.oid), 0) END AS rows_read,
       CASE '@MODE@' WHEN 'chain' THEN v.k % @N@ + 1 ELSE CASE WHEN v.k % @N@ = 0 THEN 1 ELSE 2 END END AS lists
  FROM a.ver v;

SELECT '@MODE@', @N@,
  (SELECT count(*) FROM full_i), (SELECT count(*) FROM ops_i), (SELECT count(*) FROM base_i),
  (SELECT sum(pgsize) FROM dbstat WHERE name IN ('full_i', 'ops_i', 'base_i')),
  (SELECT sum(pgsize) FROM dbstat WHERE name IN ('object_edges', 'edge_copies')),
  (SELECT max(rows_read) FROM readcost),
  (SELECT max(rows_read * 1.0 / list_len) FROM readcost),
  (SELECT max(lists) FROM readcost),
  (SELECT rows_read FROM readcost r ORDER BY rows_read DESC LIMIT 1),
  (SELECT list_len FROM readcost r ORDER BY rows_read DESC LIMIT 1),
  -- note 1357, the 2,969-row note the append measurement uses
  (SELECT max(rows_read) FROM readcost WHERE ident = '01a1e7ae19bc78788f9daf161d2fb952'),
  (SELECT max(lists) FROM readcost WHERE ident = '01a1e7ae19bc78788f9daf161d2fb952');

-- Step 5: content-defined chunked edge lists, materialised and weighed.
-- Fresh database, scratch tables as `a`, copy as `c`; @C@ substituted.
--
-- A list is cut after every child whose hash's first byte is a multiple
-- of @C@ (so a chunk averages @C@ children, and where a cut falls depends
-- only on the child, never on its position). A chunk is stored once,
-- however many lists and versions hold it; a list is its chunks in order.
-- An append rewrites only the last chunk and the list of chunks.
PRAGMA temp_store = MEMORY;
CREATE TEMP TABLE ec AS
SELECT e.p, e.seq, e.ch,
       ((instr('0123456789ABCDEF', substr(hex(o.hash), 1, 1)) - 1) * 16
        + instr('0123456789ABCDEF', substr(hex(o.hash), 2, 1)) - 1) % @C@ = 0 AS cut
  FROM a.e e JOIN c.objects o ON o.rowid = e.ch;
CREATE TEMP TABLE en AS
SELECT p, seq, ch, coalesce(sum(cut) OVER (PARTITION BY p ORDER BY seq
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS chunk
  FROM ec;
CREATE TEMP TABLE pc AS
SELECT p, chunk, group_concat(ch, ',') AS key, count(*) AS len
  FROM (SELECT * FROM en ORDER BY p, seq) GROUP BY p, chunk;
CREATE TEMP TABLE keys (cid INTEGER PRIMARY KEY, key TEXT UNIQUE, len INTEGER, first_p INTEGER);
CREATE INDEX temp.keys_fp ON keys (first_p);
CREATE INDEX temp.en_pc ON en (p, chunk, seq);
INSERT INTO keys (key, len, first_p) SELECT key, min(len), min(p) FROM pc GROUP BY key;

CREATE TABLE chunk_i (cid INTEGER, i INTEGER, ch INTEGER, PRIMARY KEY (cid, i)) WITHOUT ROWID;
INSERT INTO chunk_i
SELECT k.cid, en.seq - (SELECT min(seq) FROM en x WHERE x.p = en.p AND x.chunk = en.chunk), en.ch
  FROM en JOIN pc ON pc.p = en.p AND pc.chunk = en.chunk JOIN keys k ON k.key = pc.key
 WHERE en.p = k.first_p;
CREATE TABLE list_i (p INTEGER, j INTEGER, cid INTEGER, PRIMARY KEY (p, j)) WITHOUT ROWID;
INSERT INTO list_i SELECT pc.p, pc.chunk, k.cid FROM pc JOIN keys k ON k.key = pc.key;

-- BLOB-keyed: a chunk is named by a 32-byte digest of its members, as an
-- object would be; the list rows name chunks by it.
CREATE TABLE chunk_b (chunk_hash BLOB, i INTEGER, child_hash BLOB, PRIMARY KEY (chunk_hash, i)) WITHOUT ROWID;
INSERT INTO chunk_b SELECT zeroblob(24) || CAST(ci.cid AS BLOB) || zeroblob(8 - length(CAST(ci.cid AS BLOB))), ci.i, o.hash
  FROM chunk_i ci JOIN c.objects o ON o.rowid = ci.ch;
CREATE TABLE list_b (parent_hash BLOB, j INTEGER, chunk_hash BLOB, PRIMARY KEY (parent_hash, j)) WITHOUT ROWID;
INSERT INTO list_b SELECT o.hash, li.j, zeroblob(24) || CAST(li.cid AS BLOB) || zeroblob(8 - length(CAST(li.cid AS BLOB)))
  FROM list_i li JOIN c.objects o ON o.rowid = li.p;
VACUUM;

-- Rows a version writes: its list, plus every chunk it is first to hold.
CREATE TEMP TABLE wrote AS
SELECT v.oid, v.ident, v.n,
       (SELECT count(*) FROM list_i l WHERE l.p = v.oid)
       + coalesce((SELECT sum(k.len) FROM keys k WHERE k.first_p = v.oid), 0) AS rows_written,
       (SELECT count(*) FROM list_i l WHERE l.p = v.oid) AS chunks
  FROM a.ver v;

SELECT 'chunks', @C@,
  (SELECT count(*) FROM chunk_i), (SELECT count(*) FROM list_i),
  (SELECT sum(pgsize) FROM dbstat WHERE name IN ('chunk_i', 'list_i')),
  (SELECT sum(pgsize) FROM dbstat WHERE name IN ('chunk_b', 'list_b')),
  (SELECT max(n + chunks) FROM wrote), (SELECT max(chunks) FROM wrote),
  (SELECT round(avg(rows_written), 1) FROM wrote w WHERE w.ident = '01a1e7ae19bc78788f9daf161d2fb952' AND w.oid > (SELECT min(oid) FROM a.ver WHERE ident = w.ident)),
  (SELECT round(avg(rows_written), 1) FROM wrote w WHERE w.oid > (SELECT min(oid) FROM a.ver WHERE ident = w.ident));

-- Step 2: the size of a delta between two versions of one list.
--
-- A delta is the new list written as a sequence of ops against a base
-- list: COPY(base_seq, length) for a run of children that sit
-- consecutively in the base, and ADD(child) for a child the base does not
-- hold. A child the base holds and the new list does not is simply not
-- copied. That is the encoding a reader replays, so its op count is the
-- number of rows a writer would store.
--
-- pairs(v, b): version v written against base b. Filled by the caller.
DROP TABLE IF EXISTS pairs;
CREATE TABLE pairs (v INTEGER PRIMARY KEY, b INTEGER NOT NULL);

-- chain: every version against the version it replaced.
INSERT INTO pairs SELECT oid, prev FROM ver WHERE prev IS NOT NULL;

DROP TABLE IF EXISTS dchain;
CREATE TABLE dchain (v INTEGER PRIMARY KEY, adds INTEGER, copies INTEGER, ops INTEGER);
INSERT INTO dchain
WITH x AS (
  SELECT pr.v, ev.seq,
         (SELECT min(eb.seq) FROM e eb WHERE eb.p = pr.b AND eb.ch = ev.ch) AS bp
    FROM pairs pr JOIN e ev ON ev.p = pr.v),
y AS (SELECT v, seq, bp, lag(bp) OVER (PARTITION BY v ORDER BY seq) AS lb,
             row_number() OVER (PARTITION BY v ORDER BY seq) AS rn FROM x)
SELECT v,
       sum(bp IS NULL),
       sum(bp IS NOT NULL AND (rn = 1 OR lb IS NULL OR lb <> bp - 1)),
       sum(bp IS NULL) + sum(bp IS NOT NULL AND (rn = 1 OR lb IS NULL OR lb <> bp - 1))
  FROM y GROUP BY v;
-- a version with an empty list (n = 0) cannot be a parent here: ver only
-- holds objects with at least one edge.

SELECT 'chain deltas', count(*), sum(ops), avg(ops), max(ops) FROM dchain;

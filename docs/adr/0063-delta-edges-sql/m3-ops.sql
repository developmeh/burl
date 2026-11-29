-- Step 3: the ops themselves, for a pairs(v, b) table, into ops(v, i, a, len).
--   ADD  child:           a = child oid, len = NULL
--   COPY base[a, a+len):  a = base seq,  len = run length
-- The caller fills `pairs` first.
DROP TABLE IF EXISTS ops;
CREATE TABLE ops (v INTEGER, i INTEGER, a INTEGER, len INTEGER, PRIMARY KEY (v, i)) WITHOUT ROWID;
INSERT INTO ops
WITH x AS (
  SELECT pr.v, ev.seq, ev.ch,
         (SELECT min(eb.seq) FROM e eb WHERE eb.p = pr.b AND eb.ch = ev.ch) AS bp
    FROM pairs pr JOIN e ev ON ev.p = pr.v),
y AS (SELECT v, seq, ch, bp,
             CASE WHEN bp IS NULL THEN 1
                  WHEN lag(bp) OVER w IS NULL THEN 1
                  WHEN lag(bp) OVER w <> bp - 1 THEN 1
                  ELSE 0 END AS starts
        FROM x WINDOW w AS (PARTITION BY v ORDER BY seq)),
z AS (SELECT v, seq, ch, bp, sum(starts) OVER (PARTITION BY v ORDER BY seq) AS op FROM y)
SELECT v, op - 1,
       CASE WHEN min(bp) IS NULL THEN min(ch) ELSE min(bp) END,
       CASE WHEN min(bp) IS NULL THEN NULL ELSE count(*) END
  FROM z GROUP BY v, op;

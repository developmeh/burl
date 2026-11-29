-- Step 6: the control. Every delta, replayed against its base, must give
-- back the version's stored list exactly: same length, same child at
-- every position. Run in the scratch database after m2 (which fills
-- `pairs` with the chain) and m3 (which fills `ops` from it).
CREATE TEMP TABLE opstart AS
SELECT v, i, a, len,
       coalesce(sum(coalesce(len, 1)) OVER (PARTITION BY v ORDER BY i
                ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS at
  FROM ops;
CREATE TEMP TABLE rebuilt AS
SELECT o.v, o.at AS seq, o.a AS ch FROM opstart o WHERE o.len IS NULL
UNION ALL
SELECT o.v, o.at + (eb.seq - o.a), eb.ch
  FROM opstart o JOIN pairs pr ON pr.v = o.v
  JOIN e eb ON eb.p = pr.b AND eb.seq >= o.a AND eb.seq < o.a + o.len
 WHERE o.len IS NOT NULL;
CREATE INDEX temp.rebuilt_vs ON rebuilt (v, seq);
SELECT 'versions replayed', count(DISTINCT v) FROM rebuilt;
SELECT 'positions rebuilt', count(*), 'stored', (SELECT count(*) FROM e WHERE p IN (SELECT v FROM pairs)) FROM rebuilt;
SELECT 'stored positions the replay got wrong or missed',
       (SELECT count(*) FROM e LEFT JOIN rebuilt r ON r.v = e.p AND r.seq = e.seq
         WHERE e.p IN (SELECT v FROM pairs) AND (r.ch IS NULL OR r.ch <> e.ch));
SELECT 'replayed positions the version does not have',
       (SELECT count(*) FROM rebuilt r LEFT JOIN e ON e.p = r.v AND e.seq = r.seq WHERE e.ch IS NULL);
-- The absence control: the same comparison against a corrupted replay
-- (one COPY op shortened by one) must report at least one wrong position.
UPDATE opstart SET len = len - 1
 WHERE rowid = (SELECT min(rowid) FROM opstart WHERE len > 1);
SELECT 'mutant: positions wrong or missed (must be > 0)',
       (SELECT count(*) FROM e
          LEFT JOIN (SELECT o.v, o.at + (eb.seq - o.a) AS seq, eb.ch FROM opstart o JOIN pairs pr ON pr.v = o.v
                       JOIN e eb ON eb.p = pr.b AND eb.seq >= o.a AND eb.seq < o.a + o.len WHERE o.len IS NOT NULL
                     UNION ALL SELECT v, at, a FROM opstart WHERE len IS NULL) r
            ON r.v = e.p AND r.seq = e.seq
         WHERE e.p IN (SELECT v FROM pairs) AND (r.ch IS NULL OR r.ch <> e.ch));

-- Step 7: what a chain keeps alive. Under chain deltas a version's base
-- is an edge, so the collector keeps every base back to the keyframe
-- even when no root reaches it any more. This counts those versions on
-- a copy's real history, for one root set, against what today's
-- collector keeps. Scratch tables as main (ver, e, oidmap), copy as `c`.
-- @N@ substituted; @ROOTS@ is a WHERE clause over c.merkle_roots.
PRAGMA temp_store = MEMORY;
DROP TABLE IF EXISTS temp.r;
CREATE TEMP TABLE r (oid INTEGER PRIMARY KEY);
INSERT INTO r
WITH RECURSIVE reach(oid) AS (
  SELECT m.oid FROM c.merkle_roots mr JOIN oidmap m ON m.hash = mr.hash WHERE @ROOTS@
  UNION
  SELECT e.ch FROM e JOIN reach ON e.p = reach.oid)
SELECT oid FROM reach;

-- Bases a reachable delta pins: walk prev back to the chain's keyframe.
DROP TABLE IF EXISTS temp.pinned;
CREATE TEMP TABLE pinned (oid INTEGER PRIMARY KEY);
INSERT INTO pinned
WITH RECURSIVE up(oid, k) AS (
  SELECT v.prev, v.k - 1 FROM ver v JOIN r ON r.oid = v.oid WHERE v.k % @N@ <> 0
  UNION
  SELECT v.prev, v.k - 1 FROM ver v JOIN up ON up.oid = v.oid WHERE v.k % @N@ <> 0)
SELECT oid FROM up WHERE oid NOT IN (SELECT oid FROM r);

-- Their ADD children that nothing else keeps (blocks a later version removed).
SELECT '@N@', (SELECT count(*) FROM r) AS reachable_today,
       (SELECT count(*) FROM pinned) AS bases_pinned_extra,
       (SELECT coalesce(sum(o.size), 0) FROM pinned p JOIN c.objects o ON o.rowid = p.oid) AS their_body_bytes,
       -- the rows they keep in the delta layout: a keyframe its whole
       -- list, a delta its ops (m2's chain count) and its base row
       (SELECT coalesce(sum(CASE WHEN v.k % @N@ = 0 THEN v.n ELSE d.ops + 1 END), 0)
          FROM pinned p JOIN ver v ON v.oid = p.oid LEFT JOIN dchain d ON d.v = p.oid) AS their_edge_rows,
       (SELECT count(*) FROM (SELECT DISTINCT e.ch FROM pinned p JOIN e ON e.p = p.oid
                               WHERE e.ch NOT IN (SELECT oid FROM r) AND e.ch NOT IN (SELECT oid FROM pinned))) AS children_kept_extra,
       (SELECT coalesce(sum(o.size), 0) FROM c.objects o WHERE o.rowid IN
          (SELECT DISTINCT e.ch FROM pinned p JOIN e ON e.p = p.oid
            WHERE e.ch NOT IN (SELECT oid FROM r) AND e.ch NOT IN (SELECT oid FROM pinned))) AS their_body_bytes2;

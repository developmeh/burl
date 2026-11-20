-- Plan 188's backlog (lane-body's handoff, note 288): no golden covered a
-- long fence's window cut on BOTH sides, because the seeds rewrote the
-- fixture's thirteen lines in place. This one inserts its lines instead:
-- `A nested note` becomes a 20-line C fence (rows `row 00` to `row 19`),
-- and `Getting started` cites `row 10` (...348f010). `FenceWindow.window(20,
-- 10)` shows rows 7 to 12, with `⋯ 7 more lines` above and below (the
-- coordinator's mechanics on Q6b-2; `ui/spec/fence_window_spec.cr`).
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c000', '```c', '0000000000000000000000000348f0ff')
INSERT INTO blocks (note_id, ordinal, text, stable_id) WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 19) SELECT (SELECT id FROM notes WHERE title = 'A nested note'), printf('c%03d', i + 1), printf('row %02d', i), printf('0000000000000000000000000348f%03x', i) FROM n
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c021', '```', '0000000000000000000000000348f0fe')
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A long block, cited in its middle:' || char(10) || '![[A nested note::0000000000000000000000000348f00a|middle]]' WHERE title = 'Getting started'
INSERT INTO links (src_id, dst_id, kind) SELECT g.id, s.id, 'ref' FROM notes g, notes s WHERE g.title = 'Getting started' AND s.title = 'A nested note'

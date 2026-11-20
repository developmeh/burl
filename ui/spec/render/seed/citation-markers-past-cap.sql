-- Plan 188's backlog (burl-ff's F1, note 381): markers past MAX_CITATIONS
-- (64) were drawn but never recorded, because the recorder keyed on the
-- `cite:<n>` action and a marker past the cap has none. `A nested note`
-- becomes 66 lines with pinned ids (...188f0001 to ...188f0042), and
-- `Second root note` cites every one of them inside one sentence, so all
-- 66 are live citations, numbered in order, drawn as markers on screen.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 66) SELECT (SELECT id FROM notes WHERE title = 'A nested note'), printf('c%03d', i), 'Cited line ' || i, printf('000000000000000000000000188f%04x', i) FROM n
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Cites ' || (WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 66) SELECT group_concat('![[A nested note::' || printf('000000000000000000000000188f%04x', i) || ']]', ' ') FROM n) || ' in one sentence.' WHERE title = 'Second root note'

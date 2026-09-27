-- Plan note 188, slice 6: a citation of a BLANK source line (the support
-- seat's question, 2026-09-26). No frame draws it; the foot card must be
-- exactly the slice-1 card's empty-line behaviour -- the header, one empty
-- body row -- and nothing more. The first blank line of `A nested note`
-- gets the id `...018b` (by rowid: its blank lines share their text).
UPDATE blocks SET stable_id = '0000000000000000000000000000018b' WHERE rowid = (SELECT rowid FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '' ORDER BY ordinal LIMIT 1)
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'A blank line, cited,![[A nested note::0000000000000000000000000000018b|blank]] draws as its card.' WHERE title = 'Second root note'

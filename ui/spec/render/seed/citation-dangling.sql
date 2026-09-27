-- Plan note 188, slice 6 (frame C2): `citation-inline`'s host, with the
-- second cited line gone. Nothing pins `...0189` onto a block, so the
-- reference names a line no block carries -- which is what a deleted
-- line, or one re-minted by an opaque write, looks like. Its number
-- stays; its card is greyed in place in the foot, the label as minted.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The page count moved when the store was rebuilt,![[A nested note::00000000000000000000000000000188|Depth 2, with a bold claim]] and the matrix proved a view can rewrite a pair on drag.![[Getting started::00000000000000000000000000000189|D2 tree spike]] My own line follows.' WHERE title = 'Second root note'

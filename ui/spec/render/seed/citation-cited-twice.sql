-- Plan note 188, slice 6 (frame C3): the same line cited twice, with two
-- different labels. One citation: one number at both places, one card.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The page count moved when the store was rebuilt.![[A nested note::00000000000000000000000000000188|first]]' || char(10) || char(10) || 'Later, the same claim again, for a second argument.![[A nested note::00000000000000000000000000000188|second]]' WHERE title = 'Second root note'

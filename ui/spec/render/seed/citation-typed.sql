-- Plan note 188, slice 6: the AC as a gesture. The host, `Second root
-- note`, is an EMPTY markdown note; the scenario types a reference inside
-- a sentence and leaves edit mode, and the reading view draws the number
-- and the card. `...0188` pinned as `-nav` pins it.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '' WHERE title = 'Second root note'

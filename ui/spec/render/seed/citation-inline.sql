-- Plan note 188, slice 6 (frames C1 and C4): two references INSIDE a
-- sentence in `Second root note`, each a citation -- a raised number
-- where it sits, and its line as a card under SOURCES at the foot.
--
-- Both source lines' ids are pinned (a block's stable id is a fresh
-- UUIDv7 in every fixture otherwise): `...0188` is `A nested note`'s
-- `Depth 2` line, as `transclusion-embed-nav.sql` pins it, and
-- `...0189` is `Getting started`'s one line. C1 draws illustrative
-- words for the second; the fixture's line is `D2 tree spike.`.
--
-- The host is made a markdown note holding one paragraph, with its old
-- links, blocks, attachments and shortcuts dropped as `-nav` drops them:
-- a seed writes SQL, and nothing re-derives them.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '00000000000000000000000000000189' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started') AND text = 'D2 tree spike.'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The page count moved when the store was rebuilt,![[A nested note::00000000000000000000000000000188|Depth 2, with a bold claim]] and the matrix proved a view can rewrite a pair on drag.![[Getting started::00000000000000000000000000000189|D2 tree spike]] My own line follows.' WHERE title = 'Second root note'

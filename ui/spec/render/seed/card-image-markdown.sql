-- Plan 188, images in cards (frames IMG-2 and IMG-4): three lines of
-- `A nested note` that carry pictures, each quoted by `Second root note`
-- as a card. The ids are pinned (`...188b1`-`b3`, the ones the frames were
-- drawn with) because a block's stable id is a fresh UUIDv7 per fixture
-- and the host has to name it. The pictures themselves are attached by
-- the script (`attach:%WIDE%`, `attach:%IMAGE%`) to `A nested note`, the
-- SOURCE, and never to the host -- which is the whole point: a card that
-- resolved against the host's attachments would find nothing.
--
-- The host's old rows go first, for `transclusion-embed-nav.sql`'s reason:
-- a seed writes the body with SQL and nothing re-derives them.
UPDATE blocks SET stable_id = '000000000000000000000000000188b1', text = 'Short: ![Wide card](wide-card.png)' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '000000000000000000000000000188b2', text = 'Tall: ![Test card](test-card.png)' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- first item'
UPDATE blocks SET stable_id = '000000000000000000000000000188b3', text = 'Both: ![Wide card](wide-card.png) ![Test card](test-card.png)' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- second item'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Three cards: short, tall, and both.' || char(10) || '![[A nested note::000000000000000000000000000188b1|Short]]' || char(10) || '![[A nested note::000000000000000000000000000188b2|Tall]]' || char(10) || '![[A nested note::000000000000000000000000000188b3|Both]]' WHERE title = 'Second root note'

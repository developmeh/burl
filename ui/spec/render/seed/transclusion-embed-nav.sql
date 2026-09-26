-- Plan note 188, slice 1 (frame T2): a line of `A nested note` shown in
-- place in `Second root note` as a card.
--
-- The source line's id is pinned, because a block's stable id is a fresh
-- UUIDv7 in every fixture and the host has to name it. `...0188` is the
-- plan's note number, 32 lowercase hex like every stable id.
--
-- The host becomes a markdown note holding T3's four lines, the embed
-- alone on its own SOURCE line inside one paragraph (the coordinator's
-- Q3 ruling), which is exactly what T2 draws as text / card / text. Its
-- blocks are dropped first so `BodyBlocks.load` builds the buffer from
-- `notes.body`; the delete's materialising trigger empties the body, and
-- the UPDATE after it writes the one we want.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
--
-- The host's old `links` row (its todo.txt body linked `[[Getting started]]`)
-- and its two attachments go too, because a seed writes the body with SQL
-- and nothing re-derives either: the frames draw LINKS OUT (1) and
-- ATTACHMENTS (none).
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The claim I keep citing, which lives in another note and follows it:' || char(10) || '![[A nested note::00000000000000000000000000000188|Depth 2, with a bold claim]]' || char(10) || 'And my own line after it, back at the host''s margin with a blank row between.' WHERE title = 'Second root note'

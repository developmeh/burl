-- Plan note 188's backlog (#586, folded): a live link and a malformed
-- embed to the SAME note, on one page.
--
-- `![[A nested note::<note id>]]` names a NOTE where an embed's id names
-- a line, so no block carries it and the card is the dangling one (T4) --
-- storable from before #575, or typed by hand. `[[A nested note::<note
-- id>]]` beside it is an ordinary bound link to a note that exists, and
-- must draw live. Both carry the same {id, target}, which is the whole
-- of the bug: the dangling list recorded the embed's pair and the
-- colouring matched the link against it.
--
-- The host's old `links` row and attachments go, as in
-- transclusion-embed-dangling, because a seed writes the body with SQL
-- and nothing re-derives either.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The live link: [[A nested note::' || (SELECT stable_id FROM notes WHERE title = 'A nested note') || ']] stays blue.' || char(10) || char(10) || '![[A nested note::' || (SELECT stable_id FROM notes WHERE title = 'A nested note') || '|Depth 2, with a bold claim]]' WHERE title = 'Second root note'

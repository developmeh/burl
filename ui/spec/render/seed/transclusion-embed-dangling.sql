-- Plan note 188, slice 1 (frame T4): the same host as
-- `transclusion-embed-nav`, and the source line gone.
--
-- Nothing pins `...0188` onto a block here, so the embed names a line id
-- no block carries -- which is what a deleted line, or one re-minted by
-- an opaque write (`burl_note_set_body` in `body` mode), looks like. The
-- card is greyed, its header reads `A nested note > line missing`, and
-- its body is the label as minted.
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

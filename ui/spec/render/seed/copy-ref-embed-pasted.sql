-- Plan 188 slice 4, frame S4-7: the copied line pasted into another note.
--
-- The source line's id is pinned as in `copy-ref-embed-written`. The host,
-- `Second root note`, becomes an EMPTY markdown note, so the paste is the
-- whole body and the card is all its reading view draws. Its blocks,
-- links and attachments go first, for `transclusion-embed-nav.sql`'s
-- reasons: a seed writes the body with SQL and nothing re-derives them.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '' WHERE title = 'Second root note'

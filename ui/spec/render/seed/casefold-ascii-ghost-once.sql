-- Plan 188's backlog, P4 (measured by burl-ff): two spellings of one
-- missing note, `[[Ghost]]` and `[[ghost]]`.
--
-- Under the ASCII NOCASE rule (ADR-0030) they are ONE target -- the same
-- resolution key, so the same derived virtual note -- and LINKS OUT lists
-- it once, as its first spelling. Both still draw dangling.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'One missing note: [[Ghost]], and again: [[ghost]].' WHERE title = 'Second root note'

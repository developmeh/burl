-- Plan 188's backlog, P1 in the READING view (lane-p1): the same note as
-- bound-dead-id-spelling-shared-by-embed, one LINE id L written as plain
-- `[[Foo::L]]` and `[[Bar::L]]` (dead: they look L up as a note) and as an
-- inline `![[Bar::L]]` (live: the line exists), drawn in the reading view.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Plain: [[Foo::00000000000000000000000000000188]] and [[Bar::00000000000000000000000000000188]].' || char(10) || char(10) || 'Embed inline: ![[Bar::00000000000000000000000000000188]] here.' WHERE title = 'Second root note'

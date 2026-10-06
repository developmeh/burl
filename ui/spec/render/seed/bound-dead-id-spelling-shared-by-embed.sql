-- Plan 188's backlog, P3's side effect on P1 (the coordinator asked for it
-- measured): one id L written three ways. L is a LINE id (pinned on A
-- nested note's "Depth 2" line), so the embed `![[Bar::L]]` is LIVE, while
-- the plain `[[Foo::L]]` and `[[Bar::L]]` look L up as a NOTE and are dead.
-- The embed shares the second plain spelling, `Bar`.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Plain: [[Foo::00000000000000000000000000000188]] and [[Bar::00000000000000000000000000000188]].' || char(10) || char(10) || 'Embed inline: ![[Bar::00000000000000000000000000000188]] here.' WHERE title = 'Second root note'

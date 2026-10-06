-- Plan 188's backlog, P3 (measured by burl-ff): one DEAD bound id written
-- under two spellings, `[[Foo::D]]` and `[[Bar::D]]`.
--
-- A bound link resolves by its id and only its id (`Notes#resolve_ref`),
-- so both spellings name the same missing note and both are dangling. On
-- master only `Foo` drew dangling: `WikiLinks.distinct` keeps one entry
-- per bound id (its identity ignores the text), and `#dangling_link?`
-- then also compares the text, so `Bar` matched nothing and drew live.
-- LINKS OUT lists the dead id once, as its first spelling (lane-p3).
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'One dead id, two spellings: [[Foo::0000000000000000000000000000dead]] and [[Bar::0000000000000000000000000000dead]].' WHERE title = 'Second root note'

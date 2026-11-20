-- Plan 188's backlog, P1 inside a CARD (lane-p1read left it open): the
-- reading view colours a link by its raw source partner, but never inside
-- a card, so a card quoting a line that holds a LIVE `![[Bar::L]]` beside a
-- dead plain `[[Bar::L]]` of its pair drew the embed dangling too. L is
-- `A nested note`'s `Depth 2` line (...188), so the embed is live; the
-- plain link looks L up as a note and is dead. The quoted line is pinned
-- (...188c1) because the host has to name it.
--
-- The host's old rows go first, for `transclusion-embed-nav.sql`'s reason:
-- a seed writes the body with SQL and nothing re-derives them.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '000000000000000000000000000188c1', text = 'Mixed: [[Bar::00000000000000000000000000000188]] and ![[Bar::00000000000000000000000000000188]] here.' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- first item'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'One card:' || char(10) || '![[A nested note::000000000000000000000000000188c1|Mixed]]' WHERE title = 'Second root note'

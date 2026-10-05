-- #395 (plan 188's backlog): a note titled with a non-ASCII capital, and
-- a link to it written lower-case.
--
-- Link resolution folds case with `Burl::LinkIdentity.resolution_key`,
-- SQLite NOCASE's ASCII-only fold (ADR-0030), so `[[École]]` resolves
-- and `[[école]]` names a different, missing note. The UI used to compare
-- targets with a Unicode fold, under which the two are one: the working
-- link drew dangling, and the dangling one vanished from LINKS OUT.
--
-- "Another one" is renamed to École, and the host's `links` row to it is
-- written by hand, because a seed writes the body with SQL and nothing
-- re-derives links.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET title = 'École' WHERE title = 'Another one'
INSERT INTO links (src_id, dst_id, kind) VALUES ((SELECT id FROM notes WHERE title = 'Second root note'), (SELECT id FROM notes WHERE title = 'École'), 'ref')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'This one resolves: [[École]].' || char(10) || char(10) || 'This one does not: [[école]].' WHERE title = 'Second root note'

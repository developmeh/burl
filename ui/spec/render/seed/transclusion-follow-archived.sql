-- burl-ff's A1 (plan 188, slice 3's lane): following a LINE into an
-- ARCHIVED note opened it for editing, and the edit was saved. The
-- seed is archive-edit-refused's Archive with one line given to
-- 'Retired handoff' (188a1, an archived line linking [[Welcome]]), and a
-- host, 'Getting started', whose card quotes that line. Both doors use
-- it: the card's header (embed-follow:0) and a burl:// line link
-- (follow-link:). After the fix each lands in nav mode, so the typed
-- XYZ never reaches the note, and reselecting it re-reads the stored
-- text unchanged.
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'X2b2ugC', 'Archive', '0000000000000000000000000a2c417e')
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'V2b2ugC', 'Retired handoff', '00000000000000000000000000000538', 1)
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'W2b2ugC', 'Older handoff', '00000000000000000000000000000539', 1)
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Retired handoff'), 'b01', 'an archived line with [[Welcome]]', '000000000000000000000000000188a1')
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'Card:' || char(10) || '![[Retired handoff::000000000000000000000000000188a1|arch]]' WHERE title = 'Getting started'

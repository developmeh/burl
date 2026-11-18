-- BUG TASKCARET: no open task, so "0 open" is no target.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b001', '# All done', '00000000000000000000000000cc0001')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b002', '- [x] One', '00000000000000000000000000cc0002')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b003', '- [x] Two', '00000000000000000000000000cc0003')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'

-- BUG TASKCARET: the first open task is nested under a done one.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b001', '# Nested', '00000000000000000000000000cc0001')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b002', '- [x] Parent done', '00000000000000000000000000cc0002')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b003', '  - [ ] Child open', '00000000000000000000000000cc0003')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b004', '- [ ] Later open', '00000000000000000000000000cc0004')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'

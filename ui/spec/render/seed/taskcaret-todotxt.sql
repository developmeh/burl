-- BUG TASKCARET: a todo.txt note; its first open line is line 2.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b001', 'x 2026-11-01 Finished thing', '00000000000000000000000000cc0001')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b002', '(A) Open thing +burl', '00000000000000000000000000cc0002')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b003', 'Another open thing', '00000000000000000000000000cc0003')
UPDATE notes SET format = 'todotxt' WHERE title = 'Getting started'

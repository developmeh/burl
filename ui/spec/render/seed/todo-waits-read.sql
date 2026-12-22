-- REVIEW 2894 (frame due-1-waits): the recipe is accepted by the script, and the todo.txt line due today has no record on this computer.
-- Its lines have ids, as burl writes them: a line with none has no mark.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a551', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Todo', '0000000000000000000000000000a550', 'todotxt', '(A) Call Mom @phone +family' || char(10) || 'x 2026-08-22 Run [[Tidy the inbox]] due:2026-08-22 rec:1d' || char(10) || 'Run [[Tidy the inbox]] due:2026-08-23 rec:1d' || char(10) || 'Buy milk @errands')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000a552')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Todo'), 'b01', '(A) Call Mom @phone +family', '0000000000000000000000000000a553')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Todo'), 'b02', 'x 2026-08-22 Run [[Tidy the inbox]] due:2026-08-22 rec:1d', '0000000000000000000000000000a554')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Todo'), 'b03', 'Run [[Tidy the inbox]] due:2026-08-23 rec:1d', '0000000000000000000000000000a555')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Todo'), 'b04', 'Buy milk @errands', '0000000000000000000000000000a556')

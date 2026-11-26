-- Plan 430 slice 6b: the todo.txt note of todo-lint-unaccepted-read, read for three frames and then edited. The marks
-- the reading frames drew must not be counted again by the editing frame.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Todo', '0000000000000000000000000000a540', 'todotxt', '(A) Call Mom @phone +family' || char(10) || 'x 2026-08-22 Run [[Tidy the inbox]] due:2026-08-22 rec:1d' || char(10) || 'Run [[Tidy the inbox]] due:2026-08-23 rec:1d' || char(10) || 'Buy milk @errands')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Tidy the inbox', '0000000000000000000000000000a541', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000a542')

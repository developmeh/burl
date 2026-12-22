-- Plan 430, ACCEPTOFF: a recipe with no Schedule: line, never accepted, that an unticked todo.txt line schedules.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000d9a0', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Todo', '0000000000000000000000000000d9a1', 'todotxt', 'Run [[Tidy the inbox]] due:2099-01-05 rec:1d')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000d9a2')

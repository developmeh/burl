-- Plan 430 slice 6b (frame todo6b-1-gutter): the same todo.txt note as todo-lint-unaccepted, in its reading view.
-- The unticked line that schedules an unaccepted recipe is marked; the ticked line above it is not.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Todo', '0000000000000000000000000000a540', 'todotxt', '(A) Call Mom @phone +family' || char(10) || 'x 2026-08-22 Run [[Tidy the inbox]] due:2026-08-22 rec:1d' || char(10) || 'Run [[Tidy the inbox]] due:2026-08-23 rec:1d' || char(10) || 'Buy milk @errands')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Tidy the inbox', '0000000000000000000000000000a541', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000a542')

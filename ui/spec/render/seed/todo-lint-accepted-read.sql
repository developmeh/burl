-- Plan 430 slice 6b: the same note as todo-lint-unaccepted-read, but the recipe is the first row and
-- the script accepts it, then moves down to the todo.txt note. The mark and its gutter are gone. The open line is due
-- a week on (2026-08-30), so accepting runs nothing: this frame is about the mark alone.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a541', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Todo', '0000000000000000000000000000a540', 'todotxt', '(A) Call Mom @phone +family' || char(10) || 'x 2026-08-22 Run [[Tidy the inbox]] due:2026-08-22 rec:1d' || char(10) || 'Run [[Tidy the inbox]] due:2026-08-30 rec:1d' || char(10) || 'Buy milk @errands')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000a542')

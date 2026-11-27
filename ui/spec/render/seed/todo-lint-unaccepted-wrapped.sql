-- Plan 430 slice 6b (frame todo6b-3-wrapped): a marked todo.txt line long enough to wrap in the
-- 800x450 window's narrow pane; the bar is on its first row and the reason wraps under its last.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Todo', '0000000000000000000000000000a540', 'todotxt', 'Run [[Tidy the inbox]] due:2026-08-23 rec:1d and then tell the team' || char(10) || 'Buy milk @errands')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Tidy the inbox', '0000000000000000000000000000a541', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000a542')

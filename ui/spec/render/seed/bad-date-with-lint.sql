-- Note 2910: one line with both marks, the recipe's and the date's.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Todo', '0000000000000000000000000000b910', 'todotxt', 'Run [[Tidy the inbox]] due:2026-02-30 rec:1d')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Tidy the inbox', '0000000000000000000000000000b911', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000b912')

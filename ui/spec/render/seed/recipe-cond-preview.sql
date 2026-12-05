-- Plan 430 RL6 (frame rl6-05): the preview of recipe-cond-skipped's recipe: running it now would skip it.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Only if [[Inbox]] has 1 open task' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531', 'todotxt', 'x 2026-08-22 call the bank')

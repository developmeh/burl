-- Plan 430 RL6 (REVIEW 2149, frame rl6-03): Inbox has one open task, so Only if ... has 1 open task is true and the run goes on.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Only if [[Inbox]] has 1 open task' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531', 'todotxt', 'call the bank')

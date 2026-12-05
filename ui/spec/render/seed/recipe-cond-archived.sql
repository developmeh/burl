-- Plan 430 RL6 backlog (1), frame rlc-04b (REVIEW 2192 item 2B): a condition naming an archived note gets a gray note, and the recipe still runs.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Date the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Date the inbox' || char(10) || '  Only if [[Old inbox]] has 1 open task' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, archived) VALUES (NULL, 'A2', 'Old inbox', '0000000000000000000000000000a532', 'todotxt', 1)

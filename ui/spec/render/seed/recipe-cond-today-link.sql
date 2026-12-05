-- Plan 430 RL6 backlog (1), frame rlc-06 (REVIEW 2192): a link with {today} in it names a different note each day, so it is left to the run and not marked.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Date the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Date the inbox' || char(10) || '  Only if [[{today}]] exists' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')

-- Plan 430 RL6 (frame rl6-02 v2): a condition outside the clause set is marked with every form there is.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Date the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Date the inbox' || char(10) || '  Only if the inbox is busy' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')

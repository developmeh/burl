-- Plan 430 RL6 backlog (1), frame rlc-02 (REVIEW 2192 item 1A): a condition naming no note is a problem, under the link, and the recipe does not run.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Date the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Date the inbox' || char(10) || '  Only if [[Inbx]] has 1 open task' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')

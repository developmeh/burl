-- Plan 430 BUG UPCRASH: a recipe (row 0) and, under Verbs (row 1), the verb
-- note it calls (row 2 once expanded), over Inbox and Old.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000e500', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Archive both box and [[Old]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Verbs', '0000000000000000000000000000e501')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000e501'), 'B0', 'Archive both', '0000000000000000000000000000e502', 'recipe', 'Verb: Archive both {a: note} and {b: note}' || char(10) || '  Doc: Archives two notes.' || char(10) || '  a: The first.' || char(10) || '  b: The second.' || char(10) || '  Rename a to "Done"' || char(10) || '  Rename b to "Done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000e503')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A3', 'Old', '0000000000000000000000000000e504')

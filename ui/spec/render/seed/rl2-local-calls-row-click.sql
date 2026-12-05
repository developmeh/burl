-- Plan 430 RL2 (REVIEW 2114): a recipe whose line 3 calls Archive both, a verb written in the
-- same note at line 6, between two renames; no verb note elsewhere has those words.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000e600', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Archive both box and [[Old]]' || char(10) || '  Rename [[Spare]] to "Spare done"' || char(10) || '' || char(10) || 'Verb: Archive both {a: note} and {b: note}' || char(10) || '  Doc: Archives two notes.' || char(10) || '  a: The first.' || char(10) || '  b: The second.' || char(10) || '  Rename a to "Done"' || char(10) || '  Rename b to "Done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000e603')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A3', 'Old', '0000000000000000000000000000e604')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A4', 'Spare', '0000000000000000000000000000e605')

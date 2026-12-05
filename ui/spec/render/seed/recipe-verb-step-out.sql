-- Plan 430 slice 4b: a recipe whose line 3 calls the verb note Archive both
-- (under Verbs) between two renames, so a run pauses before, inside and
-- after the call. All new notes, so their bodies are the seed's.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000d500', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Archive both box and [[Old]]' || char(10) || '  Rename [[Spare]] to "Spare done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Verbs', '0000000000000000000000000000d501')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000d501'), 'B0', 'Archive both', '0000000000000000000000000000d502', 'recipe', 'Verb: Archive both {a: note} and {b: note}' || char(10) || '  Doc: Archives two notes.' || char(10) || '  a: The first.' || char(10) || '  b: The second.' || char(10) || '  Rename a to "Done"' || char(10) || '  Rename b to "Done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Inbox', '0000000000000000000000000000d503')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A3', 'Old', '0000000000000000000000000000d504')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A4', 'Spare', '0000000000000000000000000000d505')

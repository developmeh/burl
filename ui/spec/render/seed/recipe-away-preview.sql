-- recipe-away-preview, its notebook moved away at frame 5 with the panel open (the seed is recipe-run-preview's).
-- Plan 430 slice 3, review 1483's run frames: a recipe as the first row,
-- over an Inbox note and Old > 2026-08-22 (the harness's yesterday).
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Schedule: every weekday at 07:00' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Rename box to "Done"' || char(10) || '  Rename "Old > {yesterday}" to "Done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Old', '0000000000000000000000000000a532')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000a532'), 'B0', '2026-08-22', '0000000000000000000000000000a533')

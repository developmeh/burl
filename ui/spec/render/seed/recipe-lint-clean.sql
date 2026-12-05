-- Plan 430 slice 2: the absence control for recipe-lint-marked. The same
-- note, every line fixed, so a frame with no marks is the code finding
-- none rather than a fixture with nothing to find.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Start my day', '0000000000000000000000000000a430', 'recipe', 'Recipe: Start my day' || char(10) || '  Schedule: every weekday at 07:00' || char(10) || '  Rename [[Second root note]] to "Done" as today_note' || char(10) || '  Rename today_note to "Done"' || char(10) || '  Rename [[Second root note]] to "Done {today}"')

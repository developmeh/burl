-- Plan 2623 slice 5b: recipe-run-again's recipe, whose one step renames
-- Inbox, over the notes every scenario starts with.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Date the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Date the inbox' || char(10) || '  Rename [[Inbox]] to "Inbox {today}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')

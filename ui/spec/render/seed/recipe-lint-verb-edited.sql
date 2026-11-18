-- Plan 430 slice 2, burl-support's break pass F1: recipe R calls verb note
-- V, and the script edits V's pattern in the app and returns to R.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Start my day', '0000000000000000000000000000a430', 'recipe', 'Recipe: Start my day' || char(10) || '  Tidy [[Second root note]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Tidy', '0000000000000000000000000000a431', 'recipe', 'Verb: Tidy {folder: note}' || char(10) || '  Doc: Tidies a folder.' || char(10) || '  folder: The note to tidy.' || char(10) || '  Archive folder')

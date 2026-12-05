-- Plan 430 slice 2, review 1483 frame lint-shadow: a verb note named like
-- the built-in Archive {id: note}, marked on its name.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Archive', '0000000000000000000000000000a430', 'recipe', 'Verb: Archive {folder: note}' || char(10) || '  Doc: Archives a folder.' || char(10) || '  folder: The note to archive.' || char(10) || '  Rename folder to "Done"')

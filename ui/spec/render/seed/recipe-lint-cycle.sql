-- Plan 430 slice 2, review 1483 frame lint-cycle: Tidy calls Sweep and
-- Sweep calls Tidy. Tidy is the open note; Sweep carries the mirror mark
-- (item 7), which recipe_spec asserts. Both are new notes: a fixture
-- note's body comes from its block rows, which an UPDATE of body misses.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy', '0000000000000000000000000000a430', 'recipe', 'Verb: Tidy {folder: note}' || char(10) || '  Doc: Tidies a folder.' || char(10) || '  folder: The note to tidy.' || char(10) || '  Sweep folder')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Sweep', '0000000000000000000000000000a431', 'recipe', 'Verb: Sweep {folder: note}' || char(10) || '  Doc: Sweeps a folder.' || char(10) || '  folder: The note to sweep.' || char(10) || '  Tidy folder')

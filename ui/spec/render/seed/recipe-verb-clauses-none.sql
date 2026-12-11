-- recipe-verb-clauses-none: preview opened on a verb with two clauses, none picked
-- Plan 430, the VERB bar's clause picker (REVIEW 2468 item 9; frames clause-picker-0N on plan 430): the verb note Tidy, with two clauses told apart by the kind of x, over X and Y.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy', '0000000000000000000000000000e600', 'recipe', 'Verb: Tidy {x: note}' || char(10) || '  Doc: Archives a note.' || char(10) || '  x: The note.' || char(10) || '  Archive x' || char(10) || '' || char(10) || 'Verb: Tidy {x: text}' || char(10) || '  Doc: Renames Y.' || char(10) || '  x: The new title.' || char(10) || '  Rename [[Y]] to x')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'X', '0000000000000000000000000000e601')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Y', '0000000000000000000000000000e602')

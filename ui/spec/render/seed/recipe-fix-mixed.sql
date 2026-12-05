-- RECIPEFIX (plan 430, REVIEW 2151, frame fix-04-mixed): two marks, one
-- with a fix. Line 2's step ends in : with nothing under it, which has
-- two answers (add a table or text block, or remove the colon), so it
-- has no fix button; line 3 is not indented, which has one.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a531', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Rename [[Second root note]] to "Done":' || char(10) || 'Rename [[Second root note]] to "Old"')

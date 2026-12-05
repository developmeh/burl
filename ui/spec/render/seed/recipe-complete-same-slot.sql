-- Plan 430 slice 2, frames auto-same-step and auto-same-slot (item 5):
-- a verb note and a plain top-level note, both called Weekly review.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Start my day', '0000000000000000000000000000a430', 'recipe', 'Recipe: Start my day')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Verbs', '0000000000000000000000000000a432')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000a432'), 'V1', 'Weekly review', '0000000000000000000000000000a446', 'recipe', 'Verb: Weekly review {week: date}' || char(10) || '  Doc: Collects the done tasks of the week into a review note.' || char(10) || '  week: Any day in the week.' || char(10) || '  Rename [[Second root note]] to "Done"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Weekly review', '0000000000000000000000000000a447')

-- RECIPEFIX (plan 430, REVIEW 2151): recipe-lint-shape's recipe, three
-- marks each with one right answer, for fix 3 on the RUN bar.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a531', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Doc: Files the inbox.' || char(10) || '  Rename [[Second root note]] to "Done"' || char(10) || 'Rename [[Second root note]] to "Old"' || char(10) || '  Schedule: a day starts' || char(10) || '    Rename [[Second root note]] to "Done"')

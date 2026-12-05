-- Plan 430 backlog (v): a recipe calls the verb note Open a page for, whose
-- {day: date} slot is given "{tomorrow}"; stepping into it shows day as a
-- date, the kind its slot declares, and not as text.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Plan tomorrow', '0000000000000000000000000000d510', 'recipe', 'Recipe: Plan tomorrow' || char(10) || '  Open a page for "{tomorrow}" in [[Page]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Verbs', '0000000000000000000000000000d511')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000d511'), 'B0', 'Open a page for', '0000000000000000000000000000d512', 'recipe', 'Verb: Open a page for {day: date} in {where: note}' || char(10) || '  Doc: Names a page for a day.' || char(10) || '  day: the day' || char(10) || '  where: the page' || char(10) || '  Rename where to "Plan {day}"' || char(10) || '  Rename where to "Plan for {day}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Page', '0000000000000000000000000000d513')

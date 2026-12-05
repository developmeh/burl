-- recipe-lint-dblclick-control: recipe-lint-marked's recipe, four marked lines, double-clicked in the editor.
-- mistakes -- a misspelt schedule word and a bare hour (line 2), a name
-- never bound (line 4), and a note binding given to a text slot (line 5).
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Start my day', '0000000000000000000000000000a430', 'recipe', 'Recipe: Start my day' || char(10) || '  Schedule: every weekdy at 7' || char(10) || '  Rename [[Second root note]] to "Done" as today_note' || char(10) || '  Rename todays_note to "Done"' || char(10) || '  Rename [[Second root note]] to today_note')

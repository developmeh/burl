-- REVIEW 2952, frame halfrun-01-a: a recipe paused after its first write, for another notebook.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Late tasks', '0000000000000000000000000000a530', 'recipe', 'Recipe: Late tasks' || char(10) || '  Add text "Late today" to [[Plan]]' || char(10) || '  Add text "Filed" to [[Day]]')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Plan', '0000000000000000000000000000a531')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Day', '0000000000000000000000000000a532')

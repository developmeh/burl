-- Plan 430 slice RL1: the marks for a recipe's shape (ADR-0064). A new
-- first note, a recipe with three lines out of place -- a step not
-- indented under its header (line 4), a Schedule: line after the steps
-- (line 5), and a step indented deeper than the others (line 6).
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a531', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Doc: Files the inbox.' || char(10) || '  Rename [[Second root note]] to "Done"' || char(10) || 'Rename [[Second root note]] to "Old"' || char(10) || '  Schedule: a day starts' || char(10) || '    Rename [[Second root note]] to "Done"')

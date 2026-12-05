-- Plan 430, "Recipe header and keywords" (Paul, 2026-11-28): a new first
-- note, a recipe with a Doc: line (line 2, its description, not a step),
-- a schedule written the old way (line 3), and a step led by Then, which
-- carries no meaning (line 5).
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Start my day', '0000000000000000000000000000a430', 'recipe', 'Recipe: Start my day' || char(10) || '  Doc: Archives the second root note each weekday.' || char(10) || '  When every weekday at 07:00' || char(10) || '  Rename [[Second root note]] to "Done" as today_note' || char(10) || '  Then Rename today_note to "Done"')

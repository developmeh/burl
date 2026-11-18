-- Plan 430 slice 3, item 8: a recipe with one lint mark runs nothing.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Broken', '0000000000000000000000000000a530', 'recipe', 'Recipe: Broken' || char(10) || '  Frob')

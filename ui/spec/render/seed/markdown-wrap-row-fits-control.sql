-- lane-wrapdrop's control: a first row that fits the 640px pane with
-- one pixel to spare (639.0, measured both before and after the fix), so
-- the rule meets a row that ends AT the edge and must not fire, and the
-- layout must not move.
UPDATE blocks SET text = 'It points at nothing in particular, and at nothing else either, which no note is called yet.' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 2)

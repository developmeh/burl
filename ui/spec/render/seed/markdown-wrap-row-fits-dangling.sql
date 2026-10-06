-- lane-wrapdrop: markdown-wrap-row-fits's text with its second link
-- dangling, which is how the defect was found. Same rows, same overflow
-- on master: the link's state never entered the measurement.
UPDATE blocks SET text = 'It points at [[Getting started]], and at [[A note nobody wrote]], which no note is called yet.' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 2)

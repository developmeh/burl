-- lane-wrapdrop (plan note 188's backlog): a paragraph whose first row
-- the old wrapper counted as 639px of a 640px pane and drew 649.2 wide,
-- so the scissor cut "yet." to "ye". The link in it is LIVE -- the note
-- it names is made here, at the root, after every demo note -- because
-- the bug has nothing to do with links: this is the case the defect was
-- first misattributed to, with the attribution taken away.
UPDATE blocks SET text = 'It points at [[Getting started]], and at [[A note nobody wrote]], which no note is called yet.' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 2)
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'zzzzzzz', 'A note nobody wrote', '0000000000000000000000000000d001')

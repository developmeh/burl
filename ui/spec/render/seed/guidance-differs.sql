-- Plan 2542, GUIDEBOX (DESIGN 2658): note 5's guidance lines changed
-- with no rehash, so they are not its stored text.
--
-- `demo_seed.cr` gives note 5 two lines through `Guidance#set`, which
-- stores and hashes them. These two statements go round `set`: the
-- first line is rewritten and the second removed, and the stored text
-- still reads as the demo wrote it. That stored text is what a press
-- accepts and what an agent is given, so it is what the box draws.
UPDATE guidance_blocks SET text = 'Keep specs short.' WHERE note_id = 5 AND ordinal = (SELECT MIN(ordinal) FROM guidance_blocks WHERE note_id = 5)
DELETE FROM guidance_blocks WHERE note_id = 5 AND ordinal = (SELECT MAX(ordinal) FROM guidance_blocks WHERE note_id = 5)

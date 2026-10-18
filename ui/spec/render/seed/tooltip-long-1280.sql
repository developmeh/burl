-- The tree tooltip's world (plan 285, BUG TOOLTIP): the demo tree with a
-- medium title on its second row and a long one on its fifth, the two
-- titles burl.burl note 813's frames were drawn with. The long one is a
-- real handoff title from burl.burl. The other tooltip scenarios on the
-- demo tree are symlinks to this file, so they share one world.
UPDATE notes SET title = 'Meeting notes from the quarterly planning session, with the follow-ups we agreed' WHERE title = 'Getting started'
UPDATE notes SET title = '2026-10-17 -- burl-44: lane-disckey abb8998e green, waits to be rebased onto master after combined run C; pincase f926fab4 fixes C''s docs break' WHERE title = 'Another one'

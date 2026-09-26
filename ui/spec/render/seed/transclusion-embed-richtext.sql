-- Plan note 188: a RICHTEXT line keeps its spans in a card (frame Q8's
-- callout, approved by Paul, 2026-09-26). `Another one` is the fixture's
-- richtext note (demo_seed.cr): its spans are bold [0,4), italic [6,12),
-- colour [18,26) on line 1, and blue "beside" [38,44) on line THREE.
--
--   c1  Bold, italic, and coloured runs              line 1: three spans
--   c3  live beside the plain text, not inside it.   line 3: one span at
--                                                    note offset 38, line
--                                                    offset 5 -- the card
--                                                    must re-base it, or
--                                                    the blue lands on the
--                                                    wrong five letters
--
-- The host is `Getting started`, made markdown, cleared first for the
-- reason `transclusion-embed-nav.sql` gives.
UPDATE blocks SET stable_id = '000000000000000000000000000188c1' WHERE note_id = (SELECT id FROM notes WHERE title = 'Another one') AND text = 'Bold, italic, and coloured runs'
UPDATE blocks SET stable_id = '000000000000000000000000000188c3' WHERE note_id = (SELECT id FROM notes WHERE title = 'Another one') AND text = 'live beside the plain text, not inside it.'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A richtext note''s first line and its third:' || char(10) || '![[Another one::000000000000000000000000000188c1|rich one]]' || char(10) || '![[Another one::000000000000000000000000000188c3|rich three]]' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')

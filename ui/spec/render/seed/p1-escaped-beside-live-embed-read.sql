-- Plan 188's backlog, P1's mirror (lane-p1): one LINE id L written twice in
-- one note, once as an ESCAPED `\![[Bar::L]]` -- a plain link, which looks
-- L up as a note and is dead -- and once as a real `![[Bar::L]]`, a LIVE
-- embed of that line. The source knows which is which; the reading view
-- reads cmark's text, where the backslash is gone and both look like embeds.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Escaped: \![[Bar::00000000000000000000000000000188]] here.' || char(10) || char(10) || '![[Bar::00000000000000000000000000000188]]' WHERE title = 'Second root note'

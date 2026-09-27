-- Plan note 188, slice 6: a cited OPEN task, whose card in the foot keeps
-- the line's look and ticks the SOURCE task (Paul, via the coordinator,
-- 2026-09-26: the foot card is the slice-1 card). `A nested note`'s first
-- item becomes `- [ ] write the ADR` with the id `...188a4`, as
-- `transclusion-embed-kinds-a.sql` makes it; the host cites it inside a
-- sentence.
UPDATE blocks SET stable_id = '000000000000000000000000000188a4', text = '- [ ] write the ADR' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- first item'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The plan says so,![[A nested note::000000000000000000000000000188a4|open task]] and it is not done.' WHERE title = 'Second root note'

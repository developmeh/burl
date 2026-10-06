-- Plan 188's backlog, Obs 2 (burl-ff on lane-o3; lane-loutrunc): in burl's
-- own 800x450 window the CONTEXT column is narrow, and a long missing title
-- was cut from the END -- taking `(new)` or `(note missing)` with it, so the
-- two kinds O3 distinguishes read the same. One unbound missing title, one
-- dead bound one, both too long for the column.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'See [[A rather long note title that will not fit]] and [[Another rather long missing title::000000000000000000000000000000dd]].' WHERE title = 'Second root note'

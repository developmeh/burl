-- Plan 188's backlog, O3 (burl-ff, measured; lane-o3): two missing things
-- spelt `Bar`. `[[Bar]]` is unbound and names no note, so creating a note
-- called Bar is what fixes it. `[[Bar::D]]` is bound to an id D that names no
-- note here, and resolves by D alone, so a new note called Bar does NOT fix
-- it. LINKS OUT listed both as `Bar (new)`.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Missing: [[Bar]] and bound [[Bar::000000000000000000000000000000dd]].' WHERE title = 'Second root note'

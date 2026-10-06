-- burl-ff's H1 (plan 188, slice 3's lane): renaming the open host does
-- not refresh its dangling lists. The host links [[Ghost]], which no note
-- is called, and quotes a line of `A nested note` that links [[Ghost]]
-- too. Renaming the host to `Ghost` makes both resolve. Before the fix,
-- `#write_rename!` called no `#refresh_dangling_links!`: the host kept
-- drawing its [[Ghost]] dangling until reselected, while the card -- whose
-- source line the rename BINDS in storage -- drew its copy live, so the
-- two disagreed on screen.
--
-- The host keeps real block rows, rewritten and extended through
-- `blocks`, whose trigger re-materialises `notes.body`: renaming a note
-- that has a body and NO blocks raises `Burl::Blocks::Error` (burl-ff's
-- H2, plan 280's backlog), which the host-clearing shape of the other
-- card seeds would trip here.
UPDATE blocks SET stable_id = '000000000000000000000000000188f1', text = '[[Ghost]] there, and [[Welcome]].' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET text = 'Host [[Ghost]] here.' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) SELECT note_id, ordinal || 'V', '![[A nested note::000000000000000000000000000188f1|ghost]]', '000000000000000000000000000188f2' FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'

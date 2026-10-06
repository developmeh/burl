-- Plan 188 R1: an undo reverses the bindings a title wrote. 'Getting
-- started' links [[Ghost]], and no note is called Ghost, so the link waits
-- to be "mentioned now, made later" (#43). Renaming 'Second root note' to
-- Ghost, or creating a note called Ghost, binds it; the undo of either has
-- to put the line back. Measured on 58776670 before the fix: the undo left
-- `[[Ghost::<id>]]` -- live and opening Second root note after a rename,
-- dangling and deaf to any later Ghost after a create.
UPDATE blocks SET text = 'Host [[Ghost]] here.' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'

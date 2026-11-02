-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frame swimlane-columns-proposed (REVIEW 1117 item 3): three {swimlane} lanes, ### Done with nothing under it drawn as an empty column counting 0.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release {board}' || char(10) || '' || char(10) || '### Todo {swimlane}' || char(10) || '' || char(10) || '- [ ] cut the notes' || char(10) || '' || char(10) || '### Doing {swimlane}' || char(10) || '' || char(10) || '- [ ] draw the lanes' || char(10) || '' || char(10) || '### Done {swimlane}' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

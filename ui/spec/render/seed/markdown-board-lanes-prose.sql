-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frame unmarked-heading-is-prose-inside-lane (REVIEW 1117 item 4, B): ### Notes has no {swimlane}, so it is prose drawn below the board, and the Doing lane runs on, so "measure the drain" is a card in Doing.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release {board}' || char(10) || '' || char(10) || '### Todo {swimlane}' || char(10) || '' || char(10) || '- [ ] cut the notes' || char(10) || '' || char(10) || '### Doing {swimlane}' || char(10) || '' || char(10) || '- [ ] draw the lanes' || char(10) || '' || char(10) || '### Notes' || char(10) || '' || char(10) || 'Ask Paul about the sync story.' || char(10) || '' || char(10) || '- [ ] measure the drain' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

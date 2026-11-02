-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frame prose-lane-drop-held (REVIEW 1119 item 1): "record the goldens" held over Doing, above "measure the drain", which sits under the prose heading ### Notes.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release {board}' || char(10) || '' || char(10) || '### Todo {swimlane}' || char(10) || '' || char(10) || '- [ ] cut the notes' || char(10) || '- [ ] record the goldens' || char(10) || '' || char(10) || '### Doing {swimlane}' || char(10) || '' || char(10) || '- [ ] draw the lanes' || char(10) || '' || char(10) || '### Notes' || char(10) || '' || char(10) || 'Ask Paul about the sync story.' || char(10) || '' || char(10) || '- [ ] measure the drain' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

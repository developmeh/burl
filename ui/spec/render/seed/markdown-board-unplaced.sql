-- Plan 1009, BOARD-VIEW: frame BR5. A bare {board} whose cards name no column: BR7's sentence, then its cards one under another, not draggable.
-- The body is seeded because its board heading's column list has commas,
-- which a scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Ideas {board}' || char(10) || '' || char(10) || '- [ ] ask about the sync story' || char(10) || '- [ ] measure the drain' || char(10) || '- [ ] draw the board' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

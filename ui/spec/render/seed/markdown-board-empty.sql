-- Plan 1009, BOARD-VIEW: frame BR7. A board with no columns and no cards says the two ways a column is made.
-- The body is seeded because its board heading's column list has commas,
-- which a scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.70 {board}' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

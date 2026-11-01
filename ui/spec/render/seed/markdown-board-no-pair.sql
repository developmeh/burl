-- Plan 1009, BOARD-VIEW: frame BR2. A card with no col: pair sits in the first column, drawn as any card there is.
-- The body is seeded because its board heading's column list has commas,
-- which a scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.69 {board: Todo, Doing, Done}' || char(10) || '' || char(10) || '- [ ] cut the v1.69 notes col:Todo' || char(10) || '- [ ] a card with no pair' || char(10) || '- [ ] boards: draw the lanes col:Doing' || char(10) || '  - [x] column headers' || char(10) || '  - [ ] cards' || char(10) || '- [x] fork guidance read-only col:Done' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

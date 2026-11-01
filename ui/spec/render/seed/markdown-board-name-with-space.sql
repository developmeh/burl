-- Plan 1009, BOARD-VIEW: frame BR6. The heading's 'In review' holds the cards whose pair is col:In-review or col:in-review, and is drawn with the heading's spelling.
-- The body is seeded because its board heading's column list has commas,
-- which a scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.69 {board: Todo, In review, Done}' || char(10) || '' || char(10) || '- [ ] cut the v1.69 notes col:Todo' || char(10) || '- [ ] tables: burl-md reads rows col:In-review' || char(10) || '- [ ] boards: draw the lanes col:in-review' || char(10) || '  - [x] column headers' || char(10) || '  - [ ] cards' || char(10) || '- [x] fork guidance read-only col:Done' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

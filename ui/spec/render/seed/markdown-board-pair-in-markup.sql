-- Plan 1009, BOARD-VIEW: frame BR4. A col: inside a code span is the card's words: the card sits in the first column with its text as written, backticks and all.
-- The body is seeded because its board heading's column list has commas,
-- which a scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.69 {board: Todo, Doing, Done}' || char(10) || '' || char(10) || '- [ ] cut the v1.69 notes col:Todo' || char(10) || '- [ ] see `col:Done` in the spec' || char(10) || '- [ ] boards: draw the lanes col:Doing' || char(10) || '  - [x] column headers' || char(10) || '  - [ ] cards' || char(10) || '- [x] fork guidance read-only col:Done' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frame headings-new-column (REVIEW 1100 item 4): Enter in the name field writes a new ### Blocked {swimlane} heading after the last lane and moves the card's line under it.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.69 {board}' || char(10) || '' || char(10) || '### Todo {swimlane}' || char(10) || '- [ ] cut the v1.69 notes' || char(10) || '- [ ] tables: burl-md reads rows' || char(10) || '' || char(10) || '### Doing {swimlane}' || char(10) || '- [ ] boards: draw the lanes' || char(10) || '  - [x] column headers' || char(10) || '  - [ ] cards' || char(10) || '- [ ] record the goldens' || char(10) || '' || char(10) || '### Done {swimlane}' || char(10) || '- [x] fork guidance read-only' || char(10) || '- [x] audit-drains' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

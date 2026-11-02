-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frames bare-board-pair-cards-as-headings and empty-board-sentence-swimlane-only (REVIEW 1117 item 1, A; 1119 item 2, B): a bare {board} with no {swimlane} heading has no columns, so its checkboxes are an ordinary checklist under the empty board's sentence, their col: pairs drawn as words.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.69 {board}' || char(10) || '' || char(10) || '- [ ] cut the v1.69 notes col:Todo' || char(10) || '- [ ] tables: burl-md reads rows col:Todo' || char(10) || '- [ ] boards: draw the lanes col:Doing' || char(10) || '- [ ] record the goldens col:Blocked' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

-- Plan 1009, BOARD-GRAMMAR and BOARD-HEADINGS-DRAG (slices 15, 16): frame empty-board-sentence-swimlane-only (REVIEW 1119 item 2, B). A board with no columns says how a column is made, naming only the headings form.
-- The body is seeded because its headings and pairs hold characters a
-- scenario's comma-separated script cannot paste.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET format = 'markdown', body = '## Release v1.70 {board}' WHERE id = (SELECT id FROM notes WHERE title = 'Examples')

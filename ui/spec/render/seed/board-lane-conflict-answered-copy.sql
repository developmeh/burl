-- Plan 1009 slice 17, BOARD-MOVE-MERGE, review 1846: the frame's board, one headings board in three lanes. The scenario moves "cut the v1.69 notes" to Doing on the copy and to Done at home, so the import queues one lane conflict.
-- The body is seeded because its headings and braces are not characters a scenario's comma-separated script can paste.
-- The ordinals are hand-made but must be keys SortKey could write, since the scenario imports a copy and a drain refuses any other (rule:ordzero): 'b0A' sits between 'b09' and 'b11' where 'b10' would end in 0.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Examples')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Examples')
UPDATE notes SET title = 'Release board', format = 'markdown', body = '## Release v1.69 {board}' || char(10) || '' || char(10) || '### Todo {swimlane}' || char(10) || '- [ ] cut the v1.69 notes' || char(10) || '- [ ] tables: burl-md reads rows' || char(10) || '' || char(10) || '### Doing {swimlane}' || char(10) || '- [ ] boards: draw the lanes' || char(10) || '- [ ] record the goldens' || char(10) || '' || char(10) || '### Done {swimlane}' || char(10) || '- [x] fork guidance read-only' || char(10) WHERE id = (SELECT id FROM notes WHERE title = 'Examples')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b01', '## Release v1.69 {board}', '00000000000000000000000000b1c001')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b02', '', '00000000000000000000000000b1c002')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b03', '### Todo {swimlane}', '00000000000000000000000000b1c003')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b04', '- [ ] cut the v1.69 notes', '00000000000000000000000000b1c004')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b05', '- [ ] tables: burl-md reads rows', '00000000000000000000000000b1c005')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b06', '', '00000000000000000000000000b1c006')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b07', '### Doing {swimlane}', '00000000000000000000000000b1c007')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b08', '- [ ] boards: draw the lanes', '00000000000000000000000000b1c008')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b09', '- [ ] record the goldens', '00000000000000000000000000b1c009')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b0A', '', '00000000000000000000000000b1c010')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b11', '### Done {swimlane}', '00000000000000000000000000b1c011')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b12', '- [x] fork guidance read-only', '00000000000000000000000000b1c012')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Release board'), 'b13', '', '00000000000000000000000000b1c013')

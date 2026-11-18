-- Plan 1501, NEXTACTION: a note with open items for Accel+] and Accel+[.
-- Its lines, 0-based, as the key counts them:
--
--    0 Open items in this note.
--    1 - [ ] first open task            open
--    2 - [x] a done task                skipped
--    4 ## Ship it? {single}             open question
--    6 - [ ] Yes / 7 - [ ] No           its options, never items
--    9 after the question               prose: ends the options list
--   10 - [ ] last open task             open
--
-- Every next-action-read-* scenario is a symlink to this file. Ordinals
-- skip any key ending in 0 (the SortKey invariant); stable_ids are
-- plain fixture ids.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b01', 'Open items in this note.', '00000000000000000000000000015001')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b02', '- [ ] first open task', '00000000000000000000000000015002')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b03', '- [x] a done task', '00000000000000000000000000015003')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b04', '', '00000000000000000000000000015004')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b05', '## Ship it? {single}', '00000000000000000000000000015005')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b06', '', '00000000000000000000000000015006')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b07', '- [ ] Yes', '00000000000000000000000000015007')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b08', '- [ ] No', '00000000000000000000000000015008')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b09', '', '00000000000000000000000000015009')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b11', 'after the question', '00000000000000000000000000015011')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b12', '- [ ] last open task', '00000000000000000000000000015012')
UPDATE notes SET format = 'markdown' WHERE id = (SELECT id FROM notes WHERE title = 'A nested note')

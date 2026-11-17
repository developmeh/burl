-- Plan 1303, slice 3: an archived note holding an unanswered question,
-- for "the link is not offered on an archived note". archive-edit-refused's
-- world, with `Retired handoff` given a question. Its blocks are written
-- before its flag, as `Archive.archive!` orders it (slice 2b) -- but this
-- question is left unanswered and unmarked, which is what an older build
-- leaves behind, and the one state where a link could wrongly be offered.
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'X2b2ugC', 'Archive', '0000000000000000000000000a2c417e')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'V2b2ugC', 'Retired handoff', '00000000000000000000000000000538', 'markdown')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000000538'), 'b01', '## Ship it? {single}', '0000000000000000000000000001b301')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000000538'), 'b02', '', '0000000000000000000000000001b302')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000000538'), 'b03', '- [ ] Yes', '0000000000000000000000000001b303')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000000538'), 'b04', '- [ ] No', '0000000000000000000000000001b304')
UPDATE notes SET archived = 1 WHERE stable_id = '00000000000000000000000000000538'

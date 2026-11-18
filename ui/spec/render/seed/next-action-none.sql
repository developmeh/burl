-- Plan 1501, NEXTACTION: a note with nothing open, so Accel+] says so in
-- the footer and leaves the reading caret where it was (none).
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b01', 'Nothing is waiting here.', '00000000000000000000000000015101')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b02', '- [x] all done', '00000000000000000000000000015102')
UPDATE notes SET format = 'markdown' WHERE id = (SELECT id FROM notes WHERE title = 'A nested note')

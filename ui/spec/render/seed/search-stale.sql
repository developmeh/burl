-- Plan 1303, slice 1: seed/search-questions-open.sql with "Ship it?"
-- closed as stale, for the frames S4, S5 and S7 on REVIEW 1306. Two
-- open questions in two notes, in tree order, one stale and one
-- answered:
--
--   Getting started   3: Keep the 16 px gutter?        open
--   A nested note     1: Ship it?                      stale
--                     6: Which platforms?              answered (Linux ticked)
--                    11: What should the release be called?   open
--
-- Each heading's `stable_id` is a UUIDv7 whose first 48 bits are a
-- pinned time (2026-10-06 16:41, 16:42, 16:43, 16:44 UTC), because a
-- result row prints "asked MM-DD HH:MM" from it and a minted id would
-- move that text on every run. The other lines' ids are plain
-- fixture ids; nothing reads a time from them.
--
-- The bodies are written as blocks, which `blocks_materialise_ai`
-- turns into `notes.body`; ordinals skip any key ending in 0, the
-- `SortKey` invariant. Every scenario named search-stale-* is a
-- symlink to this file, so they share one world.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b01', 'A short note on layout.', '0000000000000000000000000001a901')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b02', '', '0000000000000000000000000001a902')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b03', '## Keep the 16 px gutter? {single}', '01a1121701607000800000000001a903')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b04', '', '0000000000000000000000000001a904')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b05', '- [ ] Yes', '0000000000000000000000000001a905')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'Getting started'), 'b06', '- [ ] No', '0000000000000000000000000001a906')
UPDATE notes SET format = 'markdown' WHERE title = 'Getting started'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b01', '## Ship it? {single stale}', '01a11217ebc07000800000000001a911')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b02', '', '0000000000000000000000000001a912')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b03', '- [ ] Yes', '0000000000000000000000000001a913')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b04', '- [ ] Not yet', '0000000000000000000000000001a914')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b05', '', '0000000000000000000000000001a915')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b06', '## Which platforms? {multi}', '01a11218d6207000800000000001a916')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b07', '', '0000000000000000000000000001a917')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b08', '- [x] Linux', '0000000000000000000000000001a918')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b09', '- [ ] macOS', '0000000000000000000000000001a919')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b11', '', '0000000000000000000000000001a91a')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b12', '## What should the release be called? {single}', '01a11219c0807000800000000001a91b')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b13', '', '0000000000000000000000000001a91c')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'b14', '- [ ] ___', '0000000000000000000000000001a91d')
UPDATE notes SET format = 'markdown' WHERE title = 'A nested note'

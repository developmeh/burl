-- Plan 188's backlog (lane-body's handoff, note 288): no scenario covered
-- a fence nested in a list item, shown in a card. `A nested note` becomes
-- a list item holding a C fence, and `Getting started` cites the fence's
-- one code line (...348f1a1). Q2 draws a nested item at the card's
-- margin, not its source depth, and Open 348 gives a fenced line the
-- whole-block card.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c001', '- a list item', '0000000000000000000000000348f1a0')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c002', '  ```c', '0000000000000000000000000348f1af')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c003', '  int nested = 1;', '0000000000000000000000000348f1a1')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE title = 'A nested note'), 'c004', '  ```', '0000000000000000000000000348f1ae')
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A fence in a list item, cited:' || char(10) || '![[A nested note::0000000000000000000000000348f1a1|nested]]' WHERE title = 'Getting started'
INSERT INTO links (src_id, dst_id, kind) SELECT g.id, s.id, 'ref' FROM notes g, notes s WHERE g.title = 'Getting started' AND s.title = 'A nested note'

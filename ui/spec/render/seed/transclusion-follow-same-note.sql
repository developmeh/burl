-- Plan 188 slice 3, ruled 2026-10-06 (coordinator, option (a)): a card
-- quoting a line of the note it sits in. `A nested note`'s "Depth 2" line
-- becomes an embed of its own "It also points at" line, alone on its
-- source line, so it draws as a card in its own note. Following that
-- card's header enters the editor at the cited line of the SAME note,
-- and `#navigate_to!` returns early for the open note, so nothing is
-- pushed onto the Alt+Left history: `nav-back` after it changes nothing.
-- Rewritten through `blocks`, whose trigger re-materialises `notes.body`.
UPDATE blocks SET stable_id = '000000000000000000000000000188e1' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET text = '![[A nested note::000000000000000000000000000188e1|self]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2%'

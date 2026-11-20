-- Plan 188 slice 3, and its backlog (b): a card quoting a line of the
-- note it sits in. `A nested note`'s "Depth 2" line becomes an embed of
-- its own "It also points at" line (...188e1), alone on its source line,
-- so it draws as a card in its own note. Following that card's header
-- enters the editor at the cited line of the SAME note. Slice 3 accepted
-- that this pushed no history (coordinator, option (a)); (b) pushes the
-- place it left, so Alt+Left goes back to it. "- first item" is pinned
-- too (...188e2), so a `burl://` line link can put the reader there
-- first without a click's pixels. Rewritten through `blocks`, whose
-- trigger re-materialises `notes.body`.
UPDATE blocks SET stable_id = '000000000000000000000000000188e1' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET stable_id = '000000000000000000000000000188e2' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- first item'
UPDATE blocks SET text = '![[A nested note::000000000000000000000000000188e1|self]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2%'

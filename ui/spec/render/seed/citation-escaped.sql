-- Plan note 188, slice 6: an escaped `\![[...]]` is never a citation, and an
-- EVEN backslash run (`\\![[...]]`) is -- the backslash is what is escaped
-- (the support seat's predictions, 2026-09-26). cmark consumes escapes, so
-- only the raw source line can say which is which. One short paragraph per
-- case, so no wrap can blur the drawn text: escaped then real, and real
-- then escaped, citing the SAME line on one source line; two escaped and no
-- real one (`...018a`, which names no line, so a wrong number would show as
-- a third, greyed card); escaped right after bold, inline code, a link, and a
-- hard break (where a text node can start just after the backslash); the
-- even run; and escaped alone on its line. Exactly two numbers: the real
-- one (`...0188`) and the even run (`...0189`).
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '00000000000000000000000000000189' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started') AND text = 'D2 tree spike.'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Escaped \![[A nested note::00000000000000000000000000000188|e1]] then real![[A nested note::00000000000000000000000000000188|r]] one.' || char(10) || char(10) || 'Real![[A nested note::00000000000000000000000000000188|r2]] then escaped \![[A nested note::00000000000000000000000000000188|e0]] one.' || char(10) || char(10) || 'Only escaped \![[Welcome::0000000000000000000000000000018a|x1]] and \![[Welcome::0000000000000000000000000000018a|x2]] here.' || char(10) || char(10) || '**bold**\![[A nested note::00000000000000000000000000000188|e2]] after bold.' || char(10) || char(10) || '`code`\![[A nested note::00000000000000000000000000000188|e3]] after code.' || char(10) || char(10) || '[t](https://x.test)\![[A nested note::00000000000000000000000000000188|e4]] after a link.' || char(10) || char(10) || 'a hard break  ' || char(10) || '\![[A nested note::00000000000000000000000000000188|e5]] after it.' || char(10) || char(10) || 'An even run \\![[Getting started::00000000000000000000000000000189|ev]] is live.' || char(10) || char(10) || '\![[Getting started::00000000000000000000000000000189|escaped alone]]' WHERE title = 'Second root note'

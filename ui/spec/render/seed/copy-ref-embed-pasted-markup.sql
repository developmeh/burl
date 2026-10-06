-- burl-ff's F1 on 37215b23, as a world: `A nested note`'s first line becomes
-- one holding all five escapes it reproduced with -- a backslashed code
-- span, star, underscore and strikethrough, and an escaped HTML tag -- so
-- the reading view draws them as literal characters and the copied label,
-- read off the rendered text, would carry them raw. Its id is pinned
-- (`...0189`) so the rules can name the pasted reference. The host is
-- emptied as in `copy-ref-embed-pasted.sql`.
UPDATE blocks SET stable_id = '00000000000000000000000000000189', text = 'a \`b\` c, \*star\*, \_under\_, \~\~strike\~\~ and &lt;b&gt;' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '' WHERE title = 'Second root note'

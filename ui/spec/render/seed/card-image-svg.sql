-- Plan 418, Paul's ruling of 2026-10-14 ("8 rows, as every picture in a card"): a
-- tall SVG quoted in an embed card. The ids are pinned as in
-- card-image-markdown.sql, whose shape this copies. phone.svg (600x1200) is
-- attached by the script to A nested note, the card's SOURCE.
UPDATE blocks SET stable_id = '000000000000000000000000000188b1', text = 'Phone: ![ID-6](phone.svg)' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'One card quoting a phone frame:' || char(10) || '![[A nested note::000000000000000000000000000188b1|Phone]]' || char(10) || char(10) || 'The paragraph after the card.' WHERE title = 'Second root note'

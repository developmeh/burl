-- Open line 348, frame L11 (A) on note 254, over plan note 188's Q6b-3
-- ("B, marked"): a card whose line is inside a fenced block shows the
-- WHOLE block, highlighted, the cited line on the stronger tint, and the
-- block's language in the card's own header.
--
-- `A nested note`'s last seven lines are rewritten into Q6b-3's
-- four-line crystal fence -- by position, because three of the fixture's
-- lines are blank and cannot be told apart by their text. A seed writes
-- `blocks.text` and the materialising trigger follows, so the body
-- agrees; ordinals are the fixture's own (a seed never mints one).
--
--   6   ```crystal
--   7   def greet(name : String) : String
--   8     "hello, #{name}"          <- 000...348c1, the cited line
--   9   end
--   10  puts greet("burl")
--   11  ```
--   12  Below the fence.
--
-- The host is `Getting started`, cleared and rewritten as in
-- `transclusion-embed-tick-source.sql`, with its one `ref` row written
-- back by hand.
UPDATE blocks SET text = '```crystal' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 6)
UPDATE blocks SET text = 'def greet(name : String) : String' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 7)
UPDATE blocks SET text = '  "hello, #{name}"', stable_id = '000000000000000000000000000348c1' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 8)
UPDATE blocks SET text = 'end' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 9)
UPDATE blocks SET text = 'puts greet("burl")' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 10)
UPDATE blocks SET text = '```' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 11)
UPDATE blocks SET text = 'Below the fence.' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 12)
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'The claim I keep citing, which lives in another note and follows it:' || char(10) || '![[A nested note::000000000000000000000000000348c1|claim]]' || char(10) || char(10) || 'And my own line after it, back at the host''s margin with a blank row between.' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO links (src_id, dst_id, kind) SELECT g.id, s.id, 'ref' FROM notes g, notes s WHERE g.title = 'Getting started' AND s.title = 'A nested note'

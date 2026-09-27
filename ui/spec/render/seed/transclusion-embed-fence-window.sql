-- Open line 348, note 254's L11 and plan note 188's Q6b-2: a fence
-- longer than the card's row budget (`FenceWindow::MAX_ROWS`, 8) is cut,
-- and the window holds the cited line, with a `⋯ N more lines` row on
-- the side that was cut. Two cards of one eleven-line C block:
--
--   the third code line cited (000...348e1): the top seven, the tint on
--     row three, and `⋯ 4 more lines` below;
--   the CLOSING fence cited (000...348e2): read as the bottom end, so
--     `⋯ 4 more lines` above and the last seven, no tint -- a fence line
--     is not a code row. Alone, that line is a bare ``` and would read
--     as an opener; the source note's parse is what says it closes.
--
-- A window cut on BOTH sides needs a block longer than the fixture's
-- thirteen lines; `ui/spec/fence_window_spec.cr` proves that case.
--
-- All thirteen of `A nested note`'s lines are rewritten by position, for
-- `transclusion-embed-fence-marked.sql`'s reason.
UPDATE blocks SET text = '```c' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 0)
UPDATE blocks SET text = '/* pick the card''s rows */' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 1)
UPDATE blocks SET text = 'int window(int n, int at) {' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 2)
UPDATE blocks SET text = '  if (n <= 8) return 0;', stable_id = '000000000000000000000000000348e1' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 3)
UPDATE blocks SET text = '  int from = at - 3;' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 4)
UPDATE blocks SET text = '  if (from < 1) from = 1;' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 5)
UPDATE blocks SET text = '  return from;' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 6)
UPDATE blocks SET text = '}' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 7)
UPDATE blocks SET text = '' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 8)
UPDATE blocks SET text = 'int main(void) {' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 9)
UPDATE blocks SET text = '  return window(20, 10);' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 10)
UPDATE blocks SET text = '}' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 11)
UPDATE blocks SET text = '```', stable_id = '000000000000000000000000000348e2' WHERE id = (SELECT id FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') ORDER BY ordinal LIMIT 1 OFFSET 12)
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A long block, cited on its third line and on its closing fence:' || char(10) || '![[A nested note::000000000000000000000000000348e1|third]]' || char(10) || '![[A nested note::000000000000000000000000000348e2|closing]]' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO links (src_id, dst_id, kind) SELECT g.id, s.id, 'ref' FROM notes g, notes s WHERE g.title = 'Getting started' AND s.title = 'A nested note'

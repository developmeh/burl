-- Plan note 188, slice 6: a BOUND wikilink whose text half carries markup,
-- on the same line as a real citation (the support seat's prediction,
-- 2026-09-26). cmark splits `[[Getting **started**::id]]` at the bold, so
-- the source holds one more link than any single text node's literal; a
-- guard that required the two to be the same length dropped every citation
-- in the node. One paragraph per case -- bold before the citation, bold
-- after it, italic, inline code, and a plain link as the control -- each
-- citing `A nested note`'s `...0188`. `0de...02` is `Getting started`'s
-- note id in the demo fixture (demo_seed.cr, DEMO_STABLE_IDS).
--
-- Then the seat's regression probes for pairing through SourceAlign, each
-- putting before the citation something that makes the literal shorter
-- than its source: an `&amp;` entity, a `\*` escape, non-ASCII text, an
-- autolink, all four at once, and the split link with non-ASCII around it
-- (offsets measured in bytes rather than characters would drop that one).
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || '[[Getting **started**::0de00000000000000000000000000002]] then real![[A nested note::00000000000000000000000000000188|r1]] one.' || char(10) || char(10) || 'Real![[A nested note::00000000000000000000000000000188|r2]] then [[Getting **started**::0de00000000000000000000000000002]] one.' || char(10) || char(10) || '[[Getting *started*::0de00000000000000000000000000002]] and real![[A nested note::00000000000000000000000000000188|r3]] one.' || char(10) || char(10) || '[[Getting `started`::0de00000000000000000000000000002]] and real![[A nested note::00000000000000000000000000000188|r4]] one.' || char(10) || char(10) || '[[Getting started::0de00000000000000000000000000002]] and real![[A nested note::00000000000000000000000000000188|r5]] one.' || char(10) || char(10) || 'Tom &amp; Jerry![[A nested note::00000000000000000000000000000188|p1]] one.' || char(10) || char(10) || 'A \* star![[A nested note::00000000000000000000000000000188|p2]] one.' || char(10) || char(10) || 'café naïve — dash![[A nested note::00000000000000000000000000000188|p3]] one.' || char(10) || char(10) || '<http://example.com/x> then![[A nested note::00000000000000000000000000000188|p4]] one.' || char(10) || char(10) || 'Tom &amp; \* café — <http://example.com/x>![[A nested note::00000000000000000000000000000188|p5]] one.' || char(10) || char(10) || 'café [[Getting **started** naïve::0de00000000000000000000000000002]] — real![[A nested note::00000000000000000000000000000188|p6]] one.' WHERE title = 'Second root note'

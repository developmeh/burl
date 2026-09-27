-- Plan note 188, slice 6: a host whose foot is TALLER THAN THE PANE, so a
-- click that scrolls to a card has an offset of its own and cannot pass by
-- merely scrolling to the end of the note. Sixteen citations in one
-- paragraph: `A nested note`'s line (`...0188`) first, `Getting
-- started`'s (`...0189`) second, then fourteen whose ids no block
-- carries (`...0191`-`...019e`), each a greyed card in the foot.
--
-- `-marker` clicks the second number, `-context` the first CITATIONS row,
-- `-none` nothing (the control: the same world at `body_scroll 0`).
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '00000000000000000000000000000189' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started') AND text = 'D2 tree spike.'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'The page count moved,![[A nested note::00000000000000000000000000000188|Depth 2, with a bold claim]] and the matrix proved it.![[Getting started::00000000000000000000000000000189|D2 tree spike]] claim 1![[Welcome::00000000000000000000000000000191|lost claim 1]] claim 2![[Welcome::00000000000000000000000000000192|lost claim 2]] claim 3![[Welcome::00000000000000000000000000000193|lost claim 3]] claim 4![[Welcome::00000000000000000000000000000194|lost claim 4]] claim 5![[Welcome::00000000000000000000000000000195|lost claim 5]] claim 6![[Welcome::00000000000000000000000000000196|lost claim 6]] claim 7![[Welcome::00000000000000000000000000000197|lost claim 7]] claim 8![[Welcome::00000000000000000000000000000198|lost claim 8]] claim 9![[Welcome::00000000000000000000000000000199|lost claim 9]] claim 10![[Welcome::0000000000000000000000000000019a|lost claim 10]] claim 11![[Welcome::0000000000000000000000000000019b|lost claim 11]] claim 12![[Welcome::0000000000000000000000000000019c|lost claim 12]] claim 13![[Welcome::0000000000000000000000000000019d|lost claim 13]] claim 14![[Welcome::0000000000000000000000000000019e|lost claim 14]]' WHERE title = 'Second root note'

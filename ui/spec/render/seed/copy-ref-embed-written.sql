-- Plan 188 slice 4: the line `Copy reference > as embed` copies has its
-- id pinned, because a block's stable id is a fresh UUIDv7 in every
-- fixture and the copied reference names it. `...0188` is the plan's
-- note number, the id `transclusion-embed-nav` already pins.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'

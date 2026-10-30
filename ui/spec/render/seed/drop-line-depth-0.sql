-- #139: a chain of notes under "A nested note" (demo note 4, depth 2),
-- so that with every row expanded the tree draws a row at each depth
-- from 0 to 5:
--
--   0 Welcome (0)  1 Getting started (1)  2 Examples (1)
--   3 A nested note (2)  4 Depth three (3)  5 Depth four (4)
--   6 Depth five (5)  7 Another one (2)  8 Second root note (0)
--
-- The `drop-line-depth-*` scenarios carry "Second root note" to the gap
-- under "Depth five", where every depth from 0 to 6 is a legal drop, so
-- the pointer's x alone decides the depth. The rows at each depth are
-- what `rules.cr`'s drop-line invariant compares the line's x against.
--
-- Every other `drop-line-depth-*.sql` is a SYMLINK to this file, so the
-- scenarios share one world and differ only in the pointer's x.
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (4, 'V', 'Depth three', '00000000000000000000000000139003')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000139003'), 'V', 'Depth four', '00000000000000000000000000139004')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '00000000000000000000000000139004'), 'V', 'Depth five', '00000000000000000000000000139005')

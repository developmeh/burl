-- Plan note 188, slice 1: DEPTH ONE, the shapes that recursed without
-- bound on ba186c62 (burl-ui died with SIGSEGV, found by the
-- coordinator's seat). `A nested note` is the host and holds, each alone
-- on its source line:
--
--   c1  a line that embeds ITSELF
--   c2  a line embedding `Getting started`'s c3, which embeds c2 back
--   c4  a list item that embeds itself
--   c5  a quote line that embeds itself
--
-- Every card must draw its line's reference as TEXT, one level down, and
-- the frame must be taken at all: with the guard removed this scenario
-- does not render, it crashes.
UPDATE blocks SET stable_id = '000000000000000000000000000188c1', text = '![[A nested note::000000000000000000000000000188c1|me]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
UPDATE blocks SET stable_id = '000000000000000000000000000188c2', text = '![[Getting started::000000000000000000000000000188c3|there]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET stable_id = '000000000000000000000000000188c3', text = '![[A nested note::000000000000000000000000000188c2|back]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE blocks SET stable_id = '000000000000000000000000000188c4', text = '- ![[A nested note::000000000000000000000000000188c4|item]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- second item'
UPDATE blocks SET stable_id = '000000000000000000000000000188c5', text = '> ![[A nested note::000000000000000000000000000188c5|quote]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = 'draw, to list and to follow.'

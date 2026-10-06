-- Plan note 188, slice 1: the source lines that are not markdown, and the
-- cases that are deliberately NOT a card, in one host.
--
--   b1  (B) Review the render goldens +burl    todo.txt, open (frame Q7)
--   b5  x 2026-08-01 Buy milk @errands          todo.txt, done
--   b2  Start here.                             a plain note (frame Q8)
--   b3  Bold, italic, and coloured runs         a RICHTEXT line: drawn as
--                                               plain text until its own
--                                               slice (on Open)
--   b4  ```crystal                             a fence line: the whole
--                                               block it opens (Open
--                                               line 348, frame L11)
--
-- Then `\![[...]]`, alone on its line and ESCAPED: not an embed (the
-- coordinator's ruling on ba186c62), so a `!` and a link and no card. It names
-- b6, a line nothing else here cites, so it shows what an escaped embed IS:
-- a bound link whose id names no note, dangling, listed `(note missing)` (`(new)` until O3) -- which
-- is what the plan says a line id without the prefix does.
--
-- Then one line holding an embed INSIDE a sentence (a citation, slice 6:
-- it draws as a `!` and a link, no card) and an unbound `![[Title]]`
-- (prose `!` and an ordinary link; decision E is a later slice).
UPDATE blocks SET stable_id = '000000000000000000000000000188b1' WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note') AND text = '(B) Review the render goldens +burl'
UPDATE blocks SET stable_id = '000000000000000000000000000188b5' WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note') AND text = 'x 2026-08-01 Buy milk @errands'
UPDATE blocks SET stable_id = '000000000000000000000000000188b2' WHERE note_id = (SELECT id FROM notes WHERE title = 'Welcome') AND text = 'Start here.'
UPDATE blocks SET stable_id = '000000000000000000000000000188b3' WHERE note_id = (SELECT id FROM notes WHERE title = 'Another one') AND text = 'Bold, italic, and coloured runs'
UPDATE blocks SET stable_id = '000000000000000000000000000188b6' WHERE note_id = (SELECT id FROM notes WHERE title = 'Another one') AND text = 'live beside the plain text, not inside it.'
UPDATE blocks SET stable_id = '000000000000000000000000000188b4' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '```crystal'
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A todo.txt line open and done, a plain line, a richtext line and a fence line:' || char(10) || '![[Second root note::000000000000000000000000000188b1|todo]]' || char(10) || '![[Second root note::000000000000000000000000000188b5|done todo]]' || char(10) || '![[Welcome::000000000000000000000000000188b2|plain]]' || char(10) || '![[Another one::000000000000000000000000000188b3|rich]]' || char(10) || '![[A nested note::000000000000000000000000000188b4|fence]]' || char(10) || '\![[Another one::000000000000000000000000000188b6|escaped]]' || char(10) || char(10) || 'Inside a sentence ![[A nested note::00000000000000000000000000000188|Depth 2]] is not a card, and ![[Welcome]] is not an embed.' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')

-- Plan note 188, slice 1: the kinds of source line Paul approved on
-- 2026-09-26 (frames Q1, Q2, Q4 and Q5), one card each, in one host.
--
-- Six lines of `A nested note` get pinned ids; three are rewritten
-- first, because the fixture has no task and no quote. A seed writes
-- `blocks.text` and the materialising trigger follows, so the source
-- note's body agrees. The line ids are 000...188a1 to 000...188a6.
--
--   a1  # A nested note          heading, h1: heading size, colour, bold
--   a2  - second item             list item: its bullet
--   a3    - a nested one          nested item: at the card's margin
--   a4  - [ ] write the ADR       open task: the box, INERT until the
--                                 tick-through slice (Paul ruled it)
--   a5  - [x] read the ticket     done task: stays visible under the
--                                 host's Hide done (Paul, 2026-09-26)
--   a6  > The render is ...       quote: its 16px indent
--
-- And three references to a line of `Welcome` (a7) that are NOT cards --
-- inside a sentence, glued to a word (`wow![[...]]`), inside a fence. They
-- draw as links, not cards, and since slice 2 every bound embed whose line
-- exists is a `ref` row whatever it draws as (the coordinator, 2026-09-26,
-- superseding the ruling on ba186c62 that LINKS OUT lists only cards), so
-- LINKS OUT lists `Welcome` beside `A nested note`.
--
-- The host is `Getting started`, made markdown. Its own two tasks at
-- the foot are what `-hide-done` hides, beside the embedded one it
-- must not. Its blocks, links and nothing else are cleared first, for
-- the reason `transclusion-embed-nav.sql` gives. The two `ref` rows the app
-- derives from the new body are then written back by hand -- a seed's
-- SQL derives none (`transclusion-backlinks-typed` is where the
-- derivation itself is proven) -- so this world is the one burl would
-- hold: `Getting started` -> `A nested note` and -> `Welcome`.
UPDATE blocks SET stable_id = '000000000000000000000000000188a1' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '# A nested note'
UPDATE blocks SET stable_id = '000000000000000000000000000188a2' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- second item'
UPDATE blocks SET stable_id = '000000000000000000000000000188a3' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '  - a nested one'
UPDATE blocks SET stable_id = '000000000000000000000000000188a4', text = '- [ ] write the ADR' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = '- first item'
UPDATE blocks SET stable_id = '000000000000000000000000000188a5', text = '- [x] read the ticket' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET stable_id = '000000000000000000000000000188a6', text = '> The render is deterministic across sessions on this host.' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = 'draw, to list and to follow.'
UPDATE blocks SET stable_id = '000000000000000000000000000188a7' WHERE note_id = (SELECT id FROM notes WHERE title = 'Welcome') AND text = 'Start here.'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'A heading, a list item, a nested item, two tasks and a quote:' || char(10) || '![[A nested note::000000000000000000000000000188a1|heading]]' || char(10) || '![[A nested note::000000000000000000000000000188a2|item]]' || char(10) || '![[A nested note::000000000000000000000000000188a3|nested]]' || char(10) || '![[A nested note::000000000000000000000000000188a4|open task]]' || char(10) || '![[A nested note::000000000000000000000000000188a5|done task]]' || char(10) || '![[A nested note::000000000000000000000000000188a6|quote]]' || char(10) || char(10) || 'A citation of ![[Welcome::000000000000000000000000000188a7|start]] inside a sentence, and' || char(10) || 'wow![[Welcome::000000000000000000000000000188a7|wow]]' || char(10) || char(10) || '```' || char(10) || '![[Welcome::000000000000000000000000000188a7|code]]' || char(10) || '```' || char(10) || char(10) || '- [x] a done task of the host''s own' || char(10) || '- [ ] an open one of the host''s own' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')
INSERT INTO links (src_id, dst_id, kind) SELECT g.id, s.id, 'ref' FROM notes g, notes s WHERE g.title = 'Getting started' AND s.title IN ('A nested note', 'Welcome')
-- Plan 186 slice 10: the same three shaders, grain with the real source
-- the REVIEW 1506 frames draw (SE2-SE5), so the editor opens on it and
-- it compiles and links on llvmpipe. The other two stay stubs.
INSERT INTO shaders (name, source) VALUES ('grain', '#version 330' || char(10) || 'in vec2 fragTexCoord;' || char(10) || 'in vec4 fragColor;' || char(10) || 'uniform vec2 resolution;   // the region''s own rectangle' || char(10) || 'uniform vec4 fg;' || char(10) || 'out vec4 finalColor;' || char(10) || '' || char(10) || 'float hash(vec2 p) {' || char(10) || '    return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);' || char(10) || '}' || char(10) || '' || char(10) || 'void main() {' || char(10) || '    vec2 px = fragTexCoord * resolution;' || char(10) || '    float g = hash(floor(px));' || char(10) || '    finalColor = vec4(fragColor.rgb * (0.85 + 0.15 * g), fragColor.a);' || char(10) || '}'), ('inkpool', '#version 330'), ('wobble', '#version 330')
-- Plan 186 slice 10 C5: two shaders that fail on purpose. broken has an
-- error on line 4 and one on line 7 (SE3's "every error, each line
-- marked"); mismatch compiles but declares fragTexCoord as vec3 against
-- the default vertex shader's vec2, so it does not link.
INSERT INTO shaders (name, source) VALUES ('broken', '#version 330' || char(10) || 'in vec2 fragTexCoord;' || char(10) || 'out vec4 finalColor;' || char(10) || 'float k = undeclaredThing;' || char(10) || 'void main() {' || char(10) || '    vec3 c = vec3(1.0);' || char(10) || '    finalColor = vec4(c, missing);' || char(10) || '}'), ('mismatch', '#version 330' || char(10) || 'in vec3 fragTexCoord;' || char(10) || 'out vec4 finalColor;' || char(10) || 'void main() {' || char(10) || '    finalColor = vec4(fragTexCoord, 1.0);' || char(10) || '}')

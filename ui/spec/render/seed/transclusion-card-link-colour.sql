-- Plan 188 backlog: a card colours its links as its SOURCE note does, not
-- against the HOST's dangling set. Three cards, one per arm that colours
-- a link inside a card, each source line linking a note nobody wrote and
-- one that exists:
--
--   d1  A nested note, paragraph line   -> the markdown arm
--   d2  A nested note, a fence code line -> the fence card's code rows
--   d3  Another one, its last line       -> the richtext arm
--
-- The host, `Getting started`, links neither note itself, so on master
-- every card link is coloured against a host list that holds nothing and
-- draws live: `[[A note nobody wrote]]` live in a card, dangling in its
-- own note. The control (`-host-links-too`) adds the host's own link.
--
-- The source lines are rewritten through `blocks`, whose trigger
-- re-materialises `notes.body`. `Another one`'s change is at the END of
-- its last line, so its rich spans' offsets (demo_seed.cr) still land
-- where they did. The host is cleared first for the reason
-- `transclusion-embed-nav.sql` gives.
--
-- The `links` row `A nested note -> Getting started` goes with the line
-- that said it: demo_seed.cr's `It also points at [[Getting started]]`,
-- rewritten below by raw UPDATE, which never re-derives `links`. Left in
-- place it is a stale edge that drew `<- A nested note` under the host's
-- BACKLINKS. Until plan 285's clean leave stopped flushing, following a
-- card into `A nested note` and coming back re-synced that note's links
-- and hid it (transclusion-follow-back); the seed now agrees with its
-- own blocks on every build.
UPDATE blocks SET stable_id = '000000000000000000000000000188d1', text = 'It also points at [[A note nobody wrote]] and [[Welcome]], two links in one card.' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'It also points at%'
UPDATE blocks SET stable_id = '000000000000000000000000000188d2', text = 'puts "hello" # [[A note nobody wrote]] and [[Welcome]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text = 'puts "hello"'
UPDATE blocks SET stable_id = '000000000000000000000000000188d3', text = 'live beside the plain text, not inside it. [[A note nobody wrote]] [[Welcome]]' WHERE note_id = (SELECT id FROM notes WHERE title = 'Another one') AND text = 'live beside the plain text, not inside it.'
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'A nested note') AND dst_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Getting started')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Getting started')
UPDATE notes SET format = 'markdown', body = '# Getting started' || char(10) || char(10) || 'Three cards whose lines link a note nobody wrote:' || char(10) || '![[A nested note::000000000000000000000000000188d1|md]]' || char(10) || '![[A nested note::000000000000000000000000000188d2|fence]]' || char(10) || '![[Another one::000000000000000000000000000188d3|rich]]' WHERE id = (SELECT id FROM notes WHERE title = 'Getting started')

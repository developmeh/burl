-- Plan note 188, slice 2: an embed typed IN THE APP derives a `ref` row,
-- so the source note lists the host under BACKLINKS.
--
-- The source line's id is pinned as `transclusion-embed-nav.sql` pins it
-- (`...0188`). The host, `Second root note`, is made an EMPTY markdown
-- note and nothing else: no embed is written here, because a seed writes
-- SQL and nothing re-derives `links` from it -- a row this file wrote
-- would prove nothing about `Notes#sync_links!`. The scenario types the
-- embed, and the autosave flush is what derives the row. Its old `links`
-- row (the todo.txt body linked `[[Getting started]]`), blocks,
-- attachments and shortcuts go, as in `-nav`.
UPDATE blocks SET stable_id = '00000000000000000000000000000188' WHERE note_id = (SELECT id FROM notes WHERE title = 'A nested note') AND text LIKE 'Depth 2,%'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '' WHERE title = 'Second root note'

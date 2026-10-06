-- Plan 188's backlog, P2 (burl-ff; lane-p1read): an ESCAPED
-- `\![[Another one::N]]`, with N the note Another one's own id, is a plain
-- link and LIVE -- beside a malformed card `![[Another one::N]]`, an embed
-- whose id names a note and no line, which is dangling. One pair, two kinds.
-- burl-ff measured the source view right on master; the reading view, which
-- reads the escaped one as an embed, drew it dangling.
UPDATE notes SET stable_id = '000000000000000000000000000000a1' WHERE title = 'Another one'
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM shortcuts WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'markdown', body = '# Second root note' || char(10) || char(10) || 'Escaped: \![[Another one::000000000000000000000000000000a1]] here.' || char(10) || char(10) || '![[Another one::000000000000000000000000000000a1]]' WHERE title = 'Second root note'
-- The one `ref` row a save writes for the live escaped link (`Notes#reconcile_links!`):
-- a seed sets the body by SQL and nothing re-syncs `links`, so without it LINKS OUT
-- listed no row for that link and the frame looked like a bug (lane-o3).
INSERT INTO links (src_id, dst_id, kind) SELECT s.id, a.id, 'ref' FROM notes s, notes a WHERE s.title = 'Second root note' AND a.title = 'Another one'

-- Plan 280 (lane-openbad): a note whose live object is in this build's
-- own tag and does not parse. Paul ruled the notebook opens and the note
-- is refused in the footer (2026-10-31; frame A of REVIEW note 989).
--
-- A twin of note 1's ("Welcome") live object, the same body with NO
-- edges, and note 1's `note_hashes` row pointed at it. The body names a
-- block and two children, so `.parse_note` refuses it for its edges --
-- the crash the plan's backlog item measured, here in `burl-note-v7`
-- because the body is copied whole and keeps its tag.
--
-- INSERTed, the original left alone, for `read-only-footer.sql`'s
-- reason: no `object_edges` row is orphaned. `randomblob(32)` for the
-- hash because nothing checks a note object's digest on read.
INSERT INTO objects (hash, kind, size, body) SELECT randomblob(32), 'note', size, body FROM objects WHERE hash = (SELECT hash FROM note_hashes WHERE note_id = 1);
UPDATE note_hashes SET hash = (SELECT hash FROM objects WHERE rowid = (SELECT MAX(rowid) FROM objects)) WHERE note_id = 1;

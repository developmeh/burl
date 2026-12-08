-- #418 (a), plan 280: two notes carry identical bytes under two names.
-- Two tier-1 rows, one on "Welcome" as alpha.md and one on "Second root
-- note" as beta.md, holding the same 59 bytes. A stripped export keeps
-- one files row for both, under the first sqlar row's name, so one
-- note's name changes, and the footer says "1 renamed". The bytes are
-- stored as they are (sz equals the blob's length), so nothing inflates;
-- content_hash is their SHA-256, computed outside SQLite.
INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data, content_hash) SELECT 'notes/' || id || '/alpha.md', id, 'alpha.md', 'text/markdown', 59, X'23206b6570742074657874202d2074686520736167652062797465732c2074776f206e616d65730a0a6f6e6520746865206f74686572207468650a', 'cd1f80035889b066c87e80fb119344fa03e8edd5848d7c72bc55bd8cc6ff967d' FROM notes WHERE title = 'Welcome' LIMIT 1;
INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data, content_hash) SELECT 'notes/' || id || '/beta.md', id, 'beta.md', 'text/markdown', 59, X'23206b6570742074657874202d2074686520736167652062797465732c2074776f206e616d65730a0a6f6e6520746865206f74686572207468650a', 'cd1f80035889b066c87e80fb119344fa03e8edd5848d7c72bc55bd8cc6ff967d' FROM notes WHERE title = 'Second root note' LIMIT 1;

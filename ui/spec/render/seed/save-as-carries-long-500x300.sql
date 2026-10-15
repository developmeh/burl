-- #420/#433: Save As at the longest counts the frames drew (sheet 4),
-- `export-stripped-carries-long-500x300`'s seed exactly: 1,248 open
-- conflicts and 37 shortcuts, at the smallest window, with a
-- 45-character name.
INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) VALUES ('seed-import-420', 'git', x'00', x'00', x'00')
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 1247) INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) SELECT 'seed-import-420', (SELECT stable_id FROM notes WHERE id = 4), 'seed-long-' || i, x'00' FROM n
INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) SELECT n.stable_id, b.stable_id, 'theirs' FROM blocks b JOIN notes n ON n.id = b.note_id ORDER BY b.id LIMIT 1
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 36) INSERT INTO shortcuts (note_id, filename, external_path) SELECT 6, 'clip-' || i || '.mp4', '/home/me/clips/clip-' || i || '.mp4' FROM n

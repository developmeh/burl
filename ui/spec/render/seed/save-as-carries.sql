-- #420/#433: a notebook carrying both conflict queues -- two rows in
-- `merge_conflicts` (an import's) and one in `write_conflicts` (a live
-- merge's) -- so Save As's hint can only say "3 open conflicts" by
-- adding the two queues. Either queue alone says 2 or 1. The import row
-- exists only to satisfy the foreign key; nothing here resolves it. The
-- live conflict sits on a real line: `WriteConflicts.pending_count`
-- counts lines that exist in `blocks`, and a made-up block id is not one.
INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) VALUES ('seed-import-420', 'git', x'00', x'00', x'00')
INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) VALUES ('seed-import-420', (SELECT stable_id FROM notes WHERE id = 4), 'seed-block-420-1', x'00')
INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) VALUES ('seed-import-420', (SELECT stable_id FROM notes WHERE id = 4), 'seed-block-420-2', x'00')
INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) SELECT n.stable_id, b.stable_id, 'theirs' FROM blocks b JOIN notes n ON n.id = b.note_id ORDER BY b.id LIMIT 1

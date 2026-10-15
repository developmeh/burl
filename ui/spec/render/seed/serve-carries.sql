-- #420/#433: `save-as-carries`'s seed exactly -- both conflict
-- queues, three rows between them -- for the Serve panel, whose fetch
-- hands over what Save As writes and says so with the same counts.
INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) VALUES ('seed-import-420', 'git', x'00', x'00', x'00')
INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) VALUES ('seed-import-420', (SELECT stable_id FROM notes WHERE id = 4), 'seed-block-420-1', x'00')
INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) VALUES ('seed-import-420', (SELECT stable_id FROM notes WHERE id = 4), 'seed-block-420-2', x'00')
INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) SELECT n.stable_id, b.stable_id, 'theirs' FROM blocks b JOIN notes n ON n.id = b.note_id ORDER BY b.id LIMIT 1

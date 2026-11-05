-- Plan 369 slice 2, REVIEW 1135 item 4: a notebook as an older build left
-- it, before the catch-up existed. What changed is on, this device adopted
-- that switch-on (its baseline names the setting's row), and it holds a
-- row for every note but "Another one" -- created after the snapshot, so
-- it has none -- and no catch-up mark. The device is the harness's
-- pinned `burl-demo-fixture`.
INSERT INTO file_settings (key, value, device) VALUES ('changes_enable', 'true', 'burl-demo-fixture')
INSERT INTO note_seen_baseline (device, switch) SELECT 'burl-demo-fixture', updated_at || ' ' || device FROM file_settings WHERE key = 'changes_enable'
INSERT INTO note_seen (note_stable_id, device, seen_hash) SELECT n.stable_id, 'burl-demo-fixture', h.hash FROM notes n JOIN note_hashes h ON h.note_id = n.id WHERE n.title != 'Another one'

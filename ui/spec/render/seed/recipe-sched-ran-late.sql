-- Plan 430 slice 6 (ADR-0061, frames sched-1..4): a scheduled recipe on the harness's Sunday 2026-08-23 14:32, ran at 09:12 for 07:00.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Schedule: every day at 07:00' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Archive box' || char(10) || '  Archive "Old > {yesterday}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Old', '0000000000000000000000000000a532')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000a532'), 'B0', '2026-08-22', '0000000000000000000000000000a533')
INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) VALUES ('0000000000000000000000000000a530', '2026-08-23T07:00', 'burl-demo-fixture', 'ran', '2026-08-23T09:12', x'00', '{"written": 2}')

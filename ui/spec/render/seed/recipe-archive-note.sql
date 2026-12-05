-- Plan 430 backlog (h), frame h2-01 (REVIEW 2194, Paul's answer A): the recipe of recipe-run-controls with its two Archive steps, each with a gray note; the RUN bar as today.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000a530', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Schedule: every weekday at 07:00' || char(10) || '  Rename [[Inbox]] to "Inbox {today}" as box' || char(10) || '  Archive box' || char(10) || '  Archive "Old > {yesterday}"')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000a531')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A2', 'Old', '0000000000000000000000000000a532')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000a532'), 'B0', '2026-08-22', '0000000000000000000000000000a533')

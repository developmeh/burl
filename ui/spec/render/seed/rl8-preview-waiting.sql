-- Plan 430 RL8 unit 1, frame rl8-08 (SLICE 2467 AC 8): a read of Today after a step that moves tasks into Today.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'File the new tasks', '0000000000000000000000000000c800', 'recipe', 'Recipe: File the new tasks' || char(10) || '  Doc: Moves the Inbox tasks to Today, then every task of Today to Week.' || char(10) || '  Tasks of [[Inbox]] with status "open" as inbox' || char(10) || '  Move inbox to [[Today]]' || char(10) || '  Tasks of [[Today]] with status "open" as today_tasks' || char(10) || '  Move today_tasks to [[Week]]')
-- Each line is its own block, as in a notebook burl wrote: tasks.move edits lines.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000c801', 'todotxt', '')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000c801'), 'b01', 'Buy stamps +home', '0000000000000000000000000000c811')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000c801'), 'b02', 'Call plumber +home', '0000000000000000000000000000c812')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A2', 'Today', '0000000000000000000000000000c802', 'todotxt', '')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000000c802'), 'b01', 'Walk +health', '0000000000000000000000000000c813')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A3', 'Week', '0000000000000000000000000000c803', 'todotxt', '')

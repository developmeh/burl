-- ORSKIP (note 2943), Paul's case: a recipe deletes the text of a heading Plan does not have, with "or skip", then adds a line.
INSERT INTO notes (id, parent_id, sort_key, title, stable_id, format, body) VALUES (90090, NULL, 'A0', 'Refresh the status', '0000000000000000000000000000c890', 'recipe', 'Recipe: Refresh the status' || char(10) || '  Delete text of heading named "Status" in [[Plan]] or skip' || char(10) || '  Add text "Checked {today}." to [[Plan]]')
INSERT INTO notes (id, parent_id, sort_key, title, stable_id, format, body) VALUES (90091, NULL, 'A1', 'Plan', '0000000000000000000000000000c891', 'markdown', '## Log' || char(10) || 'Started')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES (90091, 'b01', '## Log', '0000000000000000000000000000c8b1')
INSERT INTO blocks (note_id, ordinal, text, stable_id) VALUES (90091, 'b02', 'Started', '0000000000000000000000000000c8b2')

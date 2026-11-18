-- 285 BUG CLIPLINK (burl-support C1): a code block whose [[link]] starts
-- inside the body pane at 800 px and runs past its edge, and Inbox, its
-- target, as the second row.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Clip notes', '0000000000000000000000000000c100', 'markdown', 'Notes.' || char(10) || '' || char(10) || '```' || char(10) || 'the files live in: [[Inbox]]' || char(10) || '```')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000c101')

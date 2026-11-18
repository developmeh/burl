-- 285 BUG CLIPLINK: a markdown note whose code block holds a [[link]] that
-- starts past the body pane at 800 px wide (a code line is never re-wrapped,
-- app_markdown.cr), and Inbox, its target, as the second row.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Clip notes', '0000000000000000000000000000c100', 'markdown', 'Notes.' || char(10) || '' || char(10) || '```' || char(10) || 'the screenshots are in [[Inbox]]' || char(10) || '```')
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000c101')

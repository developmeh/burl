-- Plan 430 RL7, REVIEW 2152 (frames rl7-02 to rl7-05): a recipe that is
-- not accepted, with two examples. The first passes: its Inbox sample is
-- archived, and its Expect line finds the one open task still there. The
-- second fails: its only sample is Today, so the recipe's [[Inbox]]
-- names no note where it runs. This notebook's own Inbox is never
-- touched.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tidy the inbox', '0000000000000000000000000000b701', 'recipe', 'Recipe: Tidy the inbox' || char(10) || '  Archive [[Inbox]]' || char(10) || '' || char(10) || 'Example: archives the inbox' || char(10) || '  Sample [[Inbox]]:' || char(10) || '    """todo.txt' || char(10) || '    Buy stamps +home' || char(10) || '    """' || char(10) || '  Run' || char(10) || '  Expect [[Inbox]] has 1 open task' || char(10) || '' || char(10) || 'Example: needs its own inbox' || char(10) || '  Sample [[Today]]:' || char(10) || '    """todo.txt' || char(10) || '    """' || char(10) || '  Run')
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A1', 'Inbox', '0000000000000000000000000000b702', 'todotxt', 'Call the plumber +home')

-- Note 2910: a creation date that does not exist, which only the editor shows, and a due: word.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Todo', '0000000000000000000000000000b910', 'todotxt', '2026-13-01 Pay rent due:2026-08-30' || char(10) || '(B) 2026-08-22 Book flights due:tomorrow t:30m' || char(10) || 'Rest t:2026-02-30')

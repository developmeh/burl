-- #538: one live note and one archived note carrying the same word, so
-- the archived toggle is the only thing that separates the two answers.
--
-- `search-archived-excluded.sql` is a SYMLINK to this file: the two
-- scenarios share one world and differ by a single script step, which is
-- what makes the band attributable to the gesture rather than to the
-- fixture.
--
-- The archived note is created FIRST and titled `A ...` so that both
-- fallback orderings -- creation order and alphabetical -- put it before
-- the live one. Live-first is therefore an answer neither fallback can
-- produce. Measured before the arms were written; tidying these titles
-- silently removes the property.
--
-- The section's identity and sort key are `archive-collapsed.sql`'s and
-- argued there.
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'X2b2ugC', 'Archive', '0000000000000000000000000a2c417e')
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'V2b2ugC', 'A retired sqlite', '00000000000000000000000000000561', 1)
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'Y2b2ugC', 'B current sqlite', '00000000000000000000000000000562')

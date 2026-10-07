-- #538: the Archive section with TWO archived notes in it.
--
-- A second world rather than a reuse of `archive-collapsed.sql`, and the
-- reason is the move arm. "An archived note cannot be moved anywhere but
-- out of Archive" needs a refusable move to exist, and with a single
-- child the only destinations still inside the section are the note's
-- own parent (where it already is) and itself. Two notes make
-- "reorder among archived siblings" a real gesture that must be refused.
--
-- `archive-rename-refused.sql` and `archive-move-refused.sql` are
-- SYMLINKS to this file, so all three refusal arms share one world by
-- construction and differ only in the gesture their script drives.
--
-- The section's identity and sort key are `archive-collapsed.sql`'s and
-- argued there: `0000000000000000000000000a2c417e` is the value of
-- `Burl::Archive::SECTION_STABLE_ID`, and `X2b2ugC` is what
-- `Notes#next_sort_key(nil)` yields on this fixture -- `after("W…")`
-- bumps the leftmost digit, and `2b2ugC` is
-- `SortKey.suffix_for("burl-demo-fixture")`. What the harness pins is
-- the fixture, not the mechanism: in real use the suffix is the writing
-- device's.
--
-- Both notes carry `archived = 1`. The column is the source of truth and
-- the reparent is the picture, so a note filed here without the flag is
-- a world no gesture in the app can produce -- and one a refusal
-- scenario could pass against for the wrong reason, since every guard
-- asks `Note#archived?` and not "is this under the Archive".
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'X2b2ugC', 'Archive', '0000000000000000000000000a2c417e')
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'V2b2ugC', 'Retired handoff', '00000000000000000000000000000538', 1)
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'W2b2ugC', 'Older handoff', '00000000000000000000000000000539', 1)

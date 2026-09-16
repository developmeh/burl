-- #538: an archived note the link picker will offer.
--
-- The picker ALWAYS shows archived notes -- no filter, no opt-out --
-- which is why the label is load-bearing here and optional in search: a
-- person composing a link cannot turn the offer off, so they have to be
-- able to see which rows are settled.
--
-- `Retired note` is titled to match the `note` query `link-picker-open`
-- already types, so this scenario differs from that one by its seed and
-- nothing else. That is the control: same script, same query, same
-- window -- `link-picker-open` asserts `link_picker_archived none` over
-- a notebook with nothing archived, and this asserts the marker over one
-- with something. Either alone is satisfied by a fixture rather than by
-- the code.
--
-- The section's identity and sort key are `archive-collapsed.sql`'s and
-- argued there.
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'X2b2ugC', 'Archive', '0000000000000000000000000a2c417e')
INSERT INTO notes (parent_id, sort_key, title, stable_id, archived) VALUES ((SELECT id FROM notes WHERE stable_id = '0000000000000000000000000a2c417e'), 'V2b2ugC', 'Retired note', '00000000000000000000000000000560', 1)

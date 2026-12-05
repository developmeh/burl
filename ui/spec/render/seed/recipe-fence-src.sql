-- Plan 430 slice 2: a markdown note with a recipe fence whose one step
-- names a note nothing carries. Edited, the fence's line is marked; its
-- prose, which would not read as a step, is not.
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Inbox cleanup', '0000000000000000000000000000a430', 'markdown', 'Screenshots pile up in the Inbox.' || char(10) || '' || char(10) || '```recipe' || char(10) || 'Rename [[Nowhere]] to "Done"' || char(10) || '```')

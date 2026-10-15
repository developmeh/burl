-- Plan 410 slice 2: frame F9. A bound link whose hidden id holds "0de0" and whose drawn text does not.
--
-- A nested note (id 4) rewritten; its blocks and links are dropped so the
-- app rebuilds them from the new body, as the other body-rewriting seeds do.
DELETE FROM blocks WHERE note_id = 4
DELETE FROM links WHERE src_id = 4
UPDATE notes SET format = 'markdown', body = '# Setup' || char(10) || '' || char(10) || 'See [[Getting started::0de00000000000000000000000000002]] before you start.' WHERE id = 4

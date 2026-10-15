-- Plan 410 slice 2: frame F8. Two done tasks hidden by Hide done, and "cable" in both of them and in one open task.
--
-- A nested note (id 4) rewritten; its blocks and links are dropped so the
-- app rebuilds them from the new body, as the other body-rewriting seeds do.
DELETE FROM blocks WHERE note_id = 4
DELETE FROM links WHERE src_id = 4
UPDATE notes SET format = 'markdown', body = '# Packing list' || char(10) || '' || char(10) || '- [ ] passport' || char(10) || '- [x] charger cable' || char(10) || '- [ ] USB cable' || char(10) || '- [x] spare cable' || char(10) || '- [ ] book' WHERE id = 4

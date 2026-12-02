-- The delete guard's views x (plan 285 DELETEGUARD): "Second root note", the demo's attachments fixture, becomes a saved view, so its x asks first.
DELETE FROM blocks WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')
DELETE FROM links WHERE src_id = (SELECT id FROM notes WHERE title = 'Second root note')
UPDATE notes SET format = 'view', body = 'burl' WHERE title = 'Second root note'

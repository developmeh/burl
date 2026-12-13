-- This machine's press for note 2 names a text the file does not hold,
-- as after a collection by a build that did not keep it. The scenario's
-- script then removes the note's guidance.
UPDATE guidance_acceptance SET guidance_hash = x'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' WHERE note_stable_id = (SELECT stable_id FROM notes WHERE id = 2);

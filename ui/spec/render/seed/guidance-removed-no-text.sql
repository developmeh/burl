-- This machine's press for note 2 names a text the file does not hold,
-- as after a collection by a build that did not keep it. The scenario's
-- script then removes the note's guidance.
--
-- A press counts only under this computer's signature (format 46), and
-- SQL cannot sign. So the notebook gets a fixed id, the press a fixed
-- time, and the signature is the one the harness's fixed host key gives
-- exactly this press. `ui/spec/demo_seed_spec.cr` computes it again and
-- names this file when it no longer agrees.
UPDATE notebook_identity SET id = '0de0000000000000000000000000b001';
UPDATE guidance_acceptance SET guidance_hash = x'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', accepted_at = '2026-01-01T00:00:00.000Z', at_counter = 0, signature = x'ae5b75ed441f6be0957bbcbc858d1f9784f319519954221dc09c5859f6432371928500f13ab5f921ecc785c481a1c5936fab8784aa8f20aaef66d31d8bcd830a' WHERE note_stable_id = (SELECT stable_id FROM notes WHERE id = 2);

-- Plan 412 F1b, frame fork-opened on REVIEW 924, mark 3: this file is a
-- fork whose top note is Welcome, so Welcome's guidance came from home
-- and is read-only here.
--
-- One row is the whole of what makes a fork's guidance read-only: the
-- `guidance_from_home` file setting naming the top note's stable id,
-- as `Fork.write!` leaves it. The mark and the refusal both read only
-- this row, so a seed needs no fork written for real. Raw SQL for
-- `guidance-disabled.sql`'s reason, and the same pinned device.
INSERT INTO file_settings (key, value, device) SELECT 'guidance_from_home', stable_id, 'burl-demo-fixture' FROM notes WHERE id = 1

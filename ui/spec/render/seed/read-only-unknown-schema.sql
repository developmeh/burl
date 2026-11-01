-- Plan 285, UNKNOWNSCHEMA: a notebook whose schema holds a column and a
-- table this build does not know -- the shape a newer burl's migration
-- leaves (lane-importspec's v31 file has exactly these two). Every write
-- to it is refused, so it opens read-only and the editor does not open.
ALTER TABLE imports ADD COLUMN state TEXT;
CREATE TABLE senders (token TEXT PRIMARY KEY);

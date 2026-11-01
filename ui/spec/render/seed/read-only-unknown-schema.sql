-- Plan 285, UNKNOWNSCHEMA: a notebook whose schema holds a column and a
-- table this build does not know -- the shape a newer burl's migration
-- leaves. Every write to it is refused, so it opens read-only and the
-- editor does not open. The names are made up, because a real version can
-- come to own one: v31 owns the two this seed first used.
ALTER TABLE imports ADD COLUMN mystery_column TEXT;
CREATE TABLE mystery_table (token TEXT PRIMARY KEY);

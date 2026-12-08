-- Plan 285, UNKNOWNSCHEMA: a notebook whose schema holds a column and a
-- table this build does not know -- the shape a newer burl's migration
-- leaves. Every write to it is refused, so it opens read-only and the
-- editor does not open. The names are made up, because a real version can
-- come to own one: v31 owns the two this seed first used.
ALTER TABLE imports ADD COLUMN mystery_column TEXT;
CREATE TABLE mystery_table (token TEXT PRIMARY KEY);
--
-- **And no write log this build can use** (plan 2320 WLOG-8). With this
-- build's `write_log` in the file, the window keeps taking typing and
-- keeps its saves there instead (`kept-mode-typed`). This scenario holds
-- the other branch, so the log goes: a missing table is not an unknown
-- object, so the schema check above is unchanged.
DROP TABLE write_log;

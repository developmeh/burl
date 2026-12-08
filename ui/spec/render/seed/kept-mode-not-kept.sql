-- Plan 2320 WLOG-8: a notebook a newer burl upgraded -- a table this build
-- does not know -- that still holds this build's write log in its frozen
-- shape, so the window keeps taking typing and its saves are kept there.
CREATE TABLE mystery_table (token TEXT PRIMARY KEY);

-- `notes` as it stood before ticket #160, replayed over a database that
-- is already current -- i.e. the *downgrade* the rest of the tree has no
-- reason to be able to perform.
--
-- It exists so `migrate_spec.cr` can build the file this ticket's whole
-- schema analysis is about: master's `notes`, with four formats and no
-- `extension`, under a `PRAGMA user_version` that some *other* lineage
-- allocated. Two of those exist today and are not hypothetical -- the
-- shader branch stamps 7 and history-153 stamps 8, into `.burl` files in
-- daily use -- and the next one will allocate past 9. A file like that
-- is the one a `version < N` guard skips in silence, and the spec that
-- catches it needs one to point at.
--
-- The version itself is deliberately *not* stamped here. The spec sets
-- it, because the interesting cases are "below 9" and "above 9" and they
-- differ in nothing else.
--
-- This is a literal copy of what `Migrate#to_v1` produced and what every
-- step through v6 left alone, not a re-derivation: `notes`' DDL did not
-- change between schema versions 1 and 6. If it ever rots, the spec
-- using it fails loudly at the schema comparison rather than quietly
-- passing, because the step under test recreates the table from its own
-- literal DDL.

CREATE TABLE notes_pre_160 (
    id            INTEGER PRIMARY KEY,
    parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
    sort_key      TEXT NOT NULL,
    title         TEXT NOT NULL,
    body          TEXT NOT NULL DEFAULT '',
    icon          TEXT,
    created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    -- SNAPSHOT, NOT A DUPLICATE (ticket #170). Four values, no 'code':
    -- that is the entire point of the fixture, which is a pre-#160
    -- `notes`. `Burl::Note::FORMATS` is the current set and this line
    -- must not track it — adding 'code' here would make the "downgrade"
    -- this file constructs indistinguishable from the schema it is
    -- supposed to be older than, and the v9 step would be tested against
    -- a table it did not have to change.
    format        TEXT NOT NULL DEFAULT 'markdown'
                  CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext')),
    rich_spans    TEXT,
    stable_id     TEXT NOT NULL UNIQUE
) STRICT;

INSERT INTO notes_pre_160
    (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
     format, rich_spans, stable_id)
SELECT id, parent_id, sort_key, title, body, icon, created_at, updated_at,
       format, rich_spans, stable_id
  FROM notes;

DROP TABLE notes;
PRAGMA legacy_alter_table = ON;
ALTER TABLE notes_pre_160 RENAME TO notes;
PRAGMA legacy_alter_table = OFF;

CREATE INDEX notes_parent_id_idx ON notes (parent_id);
CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE);

CREATE TRIGGER notes_set_updated_at
    AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans ON notes
    FOR EACH ROW
    BEGIN
        UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE id = NEW.id;
    END;

CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes BEGIN
    INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
END;

CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, body)
    VALUES ('delete', old.id, old.title, old.body);
END;

CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, body)
    VALUES ('delete', old.id, old.title, old.body);
    INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
END;

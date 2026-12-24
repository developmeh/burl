-- burl schema: notes, links, attachments. SQLite (ADR-0011).
--
-- Design rationale: docs/design/0002-schema.md. Traversal query examples:
-- backend/db/queries.sql.
--
-- This file is the *current* schema, applied whole to a brand-new
-- database. An existing `.burl` is brought here by `Burl::Migrate`
-- (backend/src/burl/migrate.cr), which is keyed on `PRAGMA user_version`
-- -- set at the bottom of this file -- and runs from `Database.open`.
-- The two must agree: `backend/spec/migrate_spec.cr` migrates a fixture
-- built from the previous schema and asserts its `sqlite_schema` matches
-- a database freshly created from this file, so drift between them fails
-- a spec rather than a user's file.
--
-- Every statement here was run against stock `sqlite3` (nixpkgs#sqlite),
-- not just read -- see docs/design/0002-schema.md's verification note.
--
-- Per-connection pragmas the application must set (not persisted in the
-- file, so every opener needs to set them -- ADR-0011):
--   PRAGMA foreign_keys = ON;   -- off by default in SQLite
--   PRAGMA journal_mode = WAL;  -- continuous durability, not just at save

CREATE TABLE notes (
    id            INTEGER PRIMARY KEY,
    parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
    -- Ordering among siblings (rows sharing the same parent_id, including
    -- NULL): a **fractional index** string, ordered by plain
    -- `ORDER BY sort_key` under SQLite's default BINARY collation
    -- (ADR-0016 part 4, ticket #44). `Burl::SortKey` owns the encoding and
    -- is the only thing that may produce one -- never hand-write a value
    -- into this column.
    --
    -- It replaced a REAL whose "insert at (before + after) / 2" convention
    -- had two failures. The one docs/design/0002-schema.md already flagged:
    -- repeated midpoint inserts exhaust the mantissa and need a renumber
    -- pass, sooner under REAL than it would have been under Postgres's
    -- arbitrary-precision numeric. The one sync adds: two offline devices
    -- computing a midpoint for the same slot get the same number, or two
    -- with no rule saying which comes first, so sibling order never
    -- converges. A fractional key is dense (there is always a string
    -- strictly between two others, so no renumber pass exists to need) and
    -- every key carries a **device suffix**, so two devices inserting into
    -- one slot produce different keys with a deterministic order between
    -- them.
    --
    -- The one invariant this column has, and the reason `Burl::SortKey` is
    -- the only writer: **a key never ends in the lowest digit `0`**. It is
    -- what keeps the space dense -- nothing sorts strictly between `V` and
    -- `V0` -- and every generated key ends in a device suffix drawn from an
    -- alphabet that excludes `0`, which is what makes it true by
    -- construction rather than by discipline.
    sort_key      TEXT NOT NULL,
    title         TEXT NOT NULL,
    -- Markdown source (docs/design/0001-ui-overview.md SS4: plain
    -- text/Markdown to start, not RTF).
    --
    -- **Since ADR-0016 part 3 (ticket #40) this column is materialised,
    -- not authored.** `blocks` below holds one row per line and is the
    -- source of truth; a trigger on that table rewrites this to
    -- `group_concat(text, char(10))` in `ordinal` order after every
    -- block write. Nothing but that trigger and `INSERT INTO notes`
    -- should ever write here -- see the `blocks` comment for why the
    -- column was kept at all rather than replaced by a view.
    body          TEXT NOT NULL DEFAULT '',
    icon          TEXT,
    created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    -- How `body` should be interpreted when rendering/editing it. Appended
    -- at the end of the table rather than next to `body`, where it would
    -- read more naturally, on purpose: `Note.from_result_set` and
    -- `Notes::RETURNING_NOTE` both read this table *positionally*, in this
    -- exact column order, so a column added at the end costs one line in
    -- each of them and a column added in the middle would renumber every
    -- read. There is no migration system yet (docs/design/0002-schema.md:
    -- schema.sql is applied directly, pre-1.0), so editing this file in
    -- place is the sanctioned way to change the schema, not an ALTER.
    --
    -- 'richtext' is burl's own minimal rich body (bold/italic/colour runs
    -- over the plain `body` text, held in `rich_spans` below), not RTF the
    -- file format, which docs/design/0001-ui-overview.md SS4 rules out.
    --
    -- 'code' (ticket #160) is a note that *is* a source file rather than
    -- one quoting a source file: its whole body is one fenced block, so
    -- there is no fence line to carry a language and `extension` below
    -- carries it instead. Nothing about `body` changes when a note
    -- becomes one -- see `Notes#set_format`, and
    -- `App#set_selected_format!` above it, on why a format switch is
    -- lossless in every direction.
    --
    -- This CHECK is the authority on the set, and `Burl::Note::FORMATS`
    -- is its mirror in Crystal — everything else that needs the set (the
    -- MCP tool schemas, the UI's format menu) derives from that constant
    -- rather than writing the values out again, which is ticket #170.
    -- The mirror exists because this line is SQL text SQLite applies
    -- before any Crystal runs, so it cannot be interpolated the other
    -- way; `backend/spec/formats_spec.cr` parses this CHECK out of
    -- `Database::SCHEMA_SQL` and fails if the two ever disagree. Adding
    -- a format means editing this line *and* that constant, and the
    -- suite says so.
    format        TEXT NOT NULL DEFAULT 'markdown'
                  CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext', 'code', 'view', 'recipe')),
    -- `view` is a smart view (#500, ADR-0041 amended): a saved filter
    -- set, one clause per block, that travels with the file and is
    -- hidden from every selection surface by `Notes#all`. Not in
    -- `Note::FORMATS` -- nothing may *switch* a note into one.
    -- Styling runs for a 'richtext' note: a JSON array of
    -- {from, to, bold, italic, color} objects whose `from`/`to` are
    -- half-open *character* offsets into `body`. See
    -- ui/src/burl_ui/rich_text.cr, which owns the shape and is the only
    -- thing that writes it.
    --
    -- Beside `body`, not inside it, and that is the whole design decision
    -- of the rich-text feature. `notes_fts` is an external-content FTS5
    -- index over `title`/`body` (below): inline markers would put markup
    -- into the search index, and any plain-text export would carry it too.
    -- Keeping `body` plain means search and export both keep working
    -- untouched, with formatting silently dropped on export -- an accepted
    -- v1 gap. The price is that every edit to `body` has to re-map these
    -- offsets (`RichText.shift`), which is why that function is specced to
    -- death.
    --
    -- NULL for every note that has never been styled, which is every
    -- non-richtext note. Appended last for exactly the reason `format`
    -- above is: `Note.from_result_set` and `Notes::RETURNING_NOTE` read
    -- this table positionally.
    rich_spans    TEXT,
    -- The identity that travels with the note (ADR-0016 part 1, ticket
    -- #48): 32 lowercase hex characters, no dashes -- a UUIDv7 rendered
    -- as `UUID#hexstring`. One representation everywhere, because this
    -- value ends up in three places that must agree byte for byte: this
    -- column, the `[[Text::id]]` half of a bound wikilink in durable user
    -- prose (#43), and the input to the content hash (#45).
    --
    -- `id` above stays what it always was -- a rowid, assigned per
    -- database, so two devices offline both create a note and both get 42.
    -- This is a *column* rather than an id-remapping scheme precisely so
    -- that stays true: `sqlar.name` is `notes/<id>/<filename>` under a
    -- CHECK constraint, and remapping would rewrite that primary key on
    -- every note with an attachment.
    --
    -- Appended last for the third time, for the third time for the same
    -- reason: this table is read positionally.
    stable_id     TEXT NOT NULL UNIQUE,
    -- The file extension a 'code' note carries (ticket #160): '.cr',
    -- '.py', '.sql'. It is what picks the highlighting profile, through
    -- `RaylibWidgets::SyntaxHighlighter.language`, which normalises
    -- '.CR' / 'cr' / 'Crystal' onto one answer and falls back to its
    -- language-less rules for anything it does not know -- so an
    -- extension nobody wrote a profile for degrades to exactly the
    -- colouring an untagged fence already gets, and this column
    -- deliberately carries no CHECK constraint listing them.
    --
    -- A column rather than the title, which was the other candidate: a
    -- code note *is* a file and `main.cr` is what a file is called, but
    -- titles are what `[[Wiki links]]` resolve against and what
    -- `#resolve_title` indexes COLLATE NOCASE, so an extension in the
    -- title would become part of every link to the note and renaming
    -- the language would rename the note.
    --
    -- NULL for every note that has never been given one, which is every
    -- note of every other format -- and for a 'code' note too, which is
    -- the "no profile" case `#language` already answers with nil-in.
    -- Not cleared when a note leaves 'code', for the same reason
    -- `rich_spans` above is not: the switch has to be reversible.
    --
    -- Appended last for the fourth time, for the fourth time for the
    -- same reason: this table is read positionally.
    extension     TEXT,
    -- Which *view* this note's body is drawn in when it is read
    -- (ticket #325): NULL for the format's own rendering, 'matrix' for
    -- the Eisenhower matrix over a todo.txt note. The text is unchanged
    -- either way -- a view is a rendering of the body and never a
    -- transformation of it, which is the whole premise of #325 -- so
    -- this column says how to *look* at the note and nothing about what
    -- the note contains.
    --
    -- No CHECK, on `extension`'s reasoning one field up rather than
    -- `format`'s. `format` enumerates a closed set the storage layer has
    -- an opinion about; views are an open set owned by whatever can draw
    -- one, and a value this build has no renderer for falls back to the
    -- format's own rendering exactly as an unknown extension falls back
    -- to the language-less rules. A CHECK here would mean a `.burl`
    -- written by a newer burl could not be *opened* by an older one,
    -- which is a much worse failure than a note opening in the view it
    -- had before.
    --
    -- **Deliberately outside the content hash, and therefore outside
    -- `notes_set_updated_at`'s column list below.** That list and
    -- `Burl::Merkle.serialize_note` name the same columns -- the
    -- `shaders` comment further down relies on the agreement in so many
    -- words -- and this is the first column to sit outside both. The
    -- reason is what a drain is for: two files whose only difference is
    -- that one of them is looking at the matrix have not disagreed
    -- about anything a merge could resolve, and every answer to that
    -- non-conflict is somebody else's screen changing under them.
    -- `updated_at` follows the hash for the same reason -- toggling a
    -- view is not editing a note, and a note that reported itself
    -- modified because it was *read* differently would be lying to the
    -- sort order and to the footer.
    --
    -- The standing rule is untouched: it forbids meta content about a
    -- ROW OR LINE that is not materialisable from the text. This is
    -- about the note, which is where `format`, `extension`, `icon`,
    -- `sort_key` and `rich_spans` already live. Which *quadrant* a task
    -- is in stays in that line's `ike:` pair and nowhere else.
    --
    -- Appended last for the fifth time, for the fifth time for the same
    -- reason: this table is read positionally.
    view          TEXT,
    -- Whether the note is archived (#538): hidden from the tree except
    -- under the root `Archive` section, read-only everywhere, and
    -- excluded from search unless a query asks for it.
    --
    -- **A column rather than "is it under the Archive section", and
    -- that fork was decided rather than defaulted.** An archived note
    -- is also reparented under one root section -- that is what the
    -- tree draws -- so ancestry *could* have been the source of truth.
    -- Three reasons it is not. Search excludes archived rows by default
    -- on **every** query, so ancestry would put a recursive CTE in the
    -- hot path of every search burl runs, at a cost nobody has
    -- measured. #540's filter grammar binds to a predicate, not to a
    -- path. And where a note sits is an organisational fact a person is
    -- free to change, while whether it is archived decides what may be
    -- written to it; one value cannot be both without the move becoming
    -- a permission change.
    --
    -- INTEGER 0/1 with a CHECK because this table is STRICT and SQLite
    -- has no boolean. NOT NULL DEFAULT 0 so every row that predates the
    -- column reads as live, which is what keeps a file opened by a
    -- build from before #538 behaving exactly as it did.
    --
    -- Appended last for the sixth time, for the sixth time for the same
    -- reason: this table is read positionally.
    archived      INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1)),
    deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

-- `notes.deleted` (ADR-0066): whether the note is in Deleted. Set on a
-- deleted note, every note under it, and the Deleted section itself. Inside
-- the hash through the tag, not a body field: a note with it set serialises
-- in the deleted twin of its tag (`burl-note-v11` to `-v14`). A column
-- rather than "is it under the Deleted section" for `archived`'s reasons
-- above, and so that a drain carries it as a state: by position, each burl
-- derived it, and an older one left a deleted note editable. Separate from
-- `archived`, so an archived note that is deleted and restored comes back
-- archived. Appended last, after `archived`, because the table is read
-- positionally.

CREATE INDEX notes_parent_id_idx ON notes (parent_id);

-- `MAX(updated_at)`, which every save asks for the lean tail's timestamp
-- (`Database#tail_timestamp`): without it, a scan of every note, 8 ms on
-- 5,000 notes (v36, plan 1509).
CREATE INDEX notes_updated_at_idx ON notes (updated_at);

-- The bell's two reads by `archived` (`RemarkNews::LIVE_SQL`,
-- `Bell::OPEN_QUESTIONS_SQL`), covering, so neither walks a row: `archived`
-- is the table's last column, after `body`. About 5 ms to under 1 and 6
-- to 2 on 5,000 notes, measured by burl-droid (v36, plan 1509 item (i)).
CREATE INDEX notes_archived_idx ON notes (archived, id, stable_id);

-- `RemarkNews::LIVE_SQL`'s second read, the deleted notes (ADR-0066).
-- Partial, because deleted notes are few and the rest never need it.
CREATE INDEX notes_deleted_idx ON notes (id, stable_id) WHERE deleted = 1;

-- Title lookup, for `Notes#resolve_title` and everything built on it
-- (ticket #41's `[[` dropdown asks it once per query; `#bind_link_ids!`
-- asks it once per unbound link on every save).
--
-- `COLLATE NOCASE` in the index, not just in the query, and that is the
-- whole point of the line: title resolution is
-- `WHERE title = :title COLLATE NOCASE`, and SQLite will only use an
-- index whose collation matches the comparison's -- an index on plain
-- `title` (BINARY) is invisible to that query and the planner keeps
-- scanning every note in the file. Checked with EXPLAIN QUERY PLAN
-- rather than assumed.
--
-- Deliberately *not* UNIQUE. Duplicate titles are normal here (two notes
-- called "Notes" under different parents), which is exactly why
-- `resolve_title` has a documented tie-break and why the dropdown shows
-- a tree path beside each candidate.
CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE);

-- recursive_triggers defaults OFF, and this trigger only re-enters itself
-- (not another trigger's table), so the UPDATE OF column list is what
-- actually stops an infinite loop: touching only updated_at doesn't match
-- it, so the second UPDATE this trigger issues doesn't re-fire itself.
--
-- ADR-0016 part 3 flagged that a `blocks` -> `notes` trigger breaks the
-- premise of the sentence above, so the premise was re-checked against
-- stock sqlite3 rather than re-reasoned. The answer is that the premise
-- was never the load-bearing part. With `recursive_triggers` OFF SQLite
-- skips a trigger only when **that same trigger** is already on the frame
-- stack (vdbe.c's OP_Program compares `SubProgram.token` against every
-- parent frame); a *different* trigger fires normally from inside one. So
-- `blocks_materialise_*` below does re-enter this trigger, deliberately --
-- a block edit is a note edit and `updated_at` should move -- and this
-- trigger still does not re-enter itself, because `updated_at` is not in
-- its own UPDATE OF list. Measured: with recursive_triggers ON a
-- self-updating trigger ran to its own depth limit, with it OFF it ran
-- exactly one level.
CREATE TRIGGER notes_set_updated_at
    AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension, archived, deleted ON notes
    FOR EACH ROW
    BEGIN
        UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE id = NEW.id;
    END;

-- ------------------------------------------------------------------- FTS5

-- External-content FTS5 index over notes: no duplicate copy of title/body,
-- notes stays the source of truth. Replaces tsvector/GIN. Weighting
-- title > body (Postgres's setweight A/B) happens at query time via
-- bm25(notes_fts, title_weight, body_weight) -- see queries.sql -- rather
-- than being baked into the index.
CREATE VIRTUAL TABLE notes_fts USING fts5(
    title, body,
    content = 'notes', content_rowid = 'id'
);

-- External-content FTS5 tables don't see changes to the source table on
-- their own -- these three triggers are the documented sync pattern
-- (sqlite.org/fts5.html SS7), including the delete-then-reinsert shape
-- UPDATE needs (a plain UPDATE would desync the index's internal state).
-- A smart view (`format = 'view'`, #500) is never indexed: Find is a
-- selection surface and a view is hidden from all of them. The WHEN on
-- insert and delete, and the two guarded statements on update, are one
-- rule written where the index is filled. **A saved search is never a
-- search result**, and this is one of three places that enforce it as
-- one rule: these triggers for Find, `Search.run` reading `Notes#all`
-- for the drawer, and `Tasks#all` selecting by format for the task
-- list. A fourth listing surface joins that rule; it does not discover
-- it by accident.
CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes WHEN new.format != 'view' BEGIN
    INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
END;

CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes WHEN old.format != 'view' BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, body)
    VALUES ('delete', old.id, old.title, old.body);
END;

--
-- The update trigger names the four columns its body reads (v36, plan
-- 1509). Unrestricted, it fired on every UPDATE of a row, and every edit
-- updates `notes` twice: the body (`blocks_materialise_au`), then
-- `updated_at` (`notes_set_updated_at`). The second run deleted and
-- re-inserted the whole body for a change to a column the index does not
-- hold: about 7 ms of every block edit on a 3,000-line note, measured.
-- `id` is in the list because the body reads `old.id` and `new.id`;
-- nothing writes `notes.id` today, and a path that ever did would still
-- move the note's entry.
CREATE TRIGGER notes_fts_au AFTER UPDATE OF id, title, body, format ON notes BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, body)
    SELECT 'delete', old.id, old.title, old.body WHERE old.format != 'view';
    INSERT INTO notes_fts(rowid, title, body)
    SELECT new.id, new.title, new.body WHERE new.format != 'view';
END;

-- --------------------------------------------------------------- blocks
--
-- ADR-0016 part 3, ticket #40. **A block is a line.**
--
--     notes.body == group_concat(blocks.text, char(10)) in ordinal order
--
-- exactly, for every note, always. A blank line is a block whose `text`
-- is the empty string, not an absence -- which is what makes the round
-- trip lossless over trailing newlines and runs of blank lines, and
-- therefore what stops the migration silently reshaping somebody's notes.
-- `Burl::Blocks` owns the split and the join and is specced on exactly
-- those bodies.
--
-- Line rather than the ADR's "paragraph": it is finer, which only helps
-- merging (different blocks in one note are not a conflict at all), it is
-- uniform across all four `format`s so no format switch has to re-block a
-- note, and it is what gives todo.txt a line identity that survives an
-- edit (#25-#27).
--
-- **`notes.body` is kept, materialised, rather than becoming a view over
-- this table.** That is the decision that makes blocks-as-truth
-- affordable at all: stock `sqlite3` and ADR-0011's recovery ladder go on
-- seeing whole documents, `notes_fts` goes on being external-content over
-- `notes(title, body)`, and `html_export.cr`/`sql_export.cr`/the Markdown
-- exporter are untouched.
CREATE TABLE blocks (
    -- A rowid, exactly as `notes.id` is, and local to this database for
    -- exactly the same reason -- see `notes.stable_id` above.
    id         INTEGER PRIMARY KEY,
    note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    -- Order within the note: a `Burl::SortKey` fractional index, the same
    -- encoding and the same device suffix `notes.sort_key` uses, ordered
    -- by plain `ORDER BY ordinal` under BINARY collation. Reused rather
    -- than reinvented on purpose (ADR-0016 part 4): block order then
    -- converges between two offline devices for free and by the identical
    -- mechanism sibling order does. A per-note integer counter was
    -- rejected -- two devices appending a block to the same note offline
    -- would both produce the same ordinal and collide on precisely the
    -- merge blocks exist to make possible.
    --
    -- Never hand-write a value here. `Burl::SortKey` is the only thing
    -- allowed to produce one, and its "no key ends in the digit 0"
    -- invariant is what keeps the space dense.
    ordinal    TEXT NOT NULL,
    -- The line. **Never contains a newline** -- that is the whole of the
    -- correspondence with `RaylibWidgets::TextEditor`'s `@lines`, whose
    -- own comment says the same thing about its elements, and it is what
    -- makes the editor's block ids a parallel array rather than a match.
    -- Not enforced by a CHECK: a stray newline is recoverable (it splits
    -- on the next `Burl::Blocks.split` round trip) and a CHECK would turn
    -- it into an exception out of an autosave.
    text       TEXT NOT NULL DEFAULT '',
    -- Block-local styling runs, same JSON shape as `notes.rich_spans` but
    -- with offsets into this block's `text` rather than into the whole
    -- body -- which is what stops `RichText.shift` being a whole-buffer
    -- concern (ADR-0016 part 3).
    --
    -- Nothing writes it yet and that is deliberate rather than an
    -- oversight: `ui/src/burl_ui/rich_text.cr` still owns note-level
    -- spans and moving it is #46's half of this work, so `notes.rich_spans`
    -- stays authoritative for the UI until then. The column exists now so
    -- the migration that adds it is the one that already runs.
    rich_spans TEXT,
    -- The identity that travels with the block. Same generator and same
    -- rendering as `notes.stable_id` -- a UUIDv7 as 32 lowercase hex, no
    -- dashes -- because it ends up in the same places and must agree byte
    -- for byte there (#48's convention, settled for blocks by ADR-0016
    -- part 3).
    stable_id  TEXT NOT NULL UNIQUE,
    -- Both halves earn their place. Uniqueness is the invariant --
    -- `group_concat` over a note with two blocks at one ordinal has no
    -- defined answer -- and the index it creates is what makes the
    -- materialising triggers below an ordered index scan rather than a
    -- sort: `EXPLAIN QUERY PLAN` reports `CO-ROUTINE` over
    -- `SEARCH blocks USING INDEX sqlite_autoindex_blocks_2 (note_id=?)`
    -- with no `USE TEMP B-TREE FOR ORDER BY` under it.
    UNIQUE (note_id, ordinal)
) STRICT;

-- Notes whose body materialisation is suspended for the rest of the
-- current transaction. **Empty at rest, and empty is the safe state**:
-- with no row here every block write materialises, so a block edited from
-- stock `sqlite3` -- by somebody who has never heard of this table --
-- still updates `notes.body` and still reindexes `notes_fts`.
--
-- It exists because the materialisation is a whole-note concatenation and
-- the triggers are FOR EACH ROW (SQLite has no statement-level trigger),
-- so a statement touching N blocks concatenates the note N times. On a
-- 1000-line note, measured with stock sqlite3: 1000 blocks rewritten in
-- one statement costs **1702 ms** with every trigger live and **6 ms**
-- inside a window here, one materialisation at the end. Editing a single
-- block is 6.8 ms either way -- the `WHEN NOT EXISTS` probe against an
-- empty table is not measurable.
--
-- `Burl::Blocks#deferring` is the only writer, it opens and closes the
-- window inside one transaction, and it materialises explicitly on the
-- way out. A row can therefore never outlive its transaction: a crash
-- rolls the window back together with the writes it was covering.
CREATE TABLE blocks_deferred (
    note_id INTEGER PRIMARY KEY
) STRICT;

-- The materialisation itself, in three triggers because SQLite has no
-- combined one.
--
-- `COALESCE(..., '')` is not decoration: `group_concat` over zero rows
-- returns NULL, and a note whose last block was just deleted would
-- otherwise fail `body`'s NOT NULL. Deleting every block of a note leaves
-- `body` empty, which is the right answer and the inverse of
-- `Burl::Blocks.split("")` producing one empty block.
--
-- The `ORDER BY` lives in a subquery rather than inside `group_concat`.
-- `group_concat(x, y ORDER BY z)` needs SQLite 3.44 (2023) to even parse,
-- and this DDL is stored in the file: ADR-0011's recovery ladder found
-- Python's bundled sqlite3 shipping 3.37, and a `.burl` whose schema an
-- old sqlite3 cannot parse is a `.burl` that cannot be opened at all. The
-- subquery form parses everywhere and was checked to keep its order
-- (blocks inserted back-to-front come out in ordinal order).
CREATE TRIGGER blocks_materialise_ai AFTER INSERT ON blocks
    WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id)
    BEGIN
        UPDATE notes
        SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                    FROM (SELECT text FROM blocks
                          WHERE note_id = NEW.note_id ORDER BY ordinal) b)
        WHERE id = NEW.note_id;
    END;

-- Both sides, and the `NEW.note_id <> OLD.note_id` guard is why: a block
-- moved from one note to another leaves the *old* note holding a body
-- that still contains it. Found by moving one (`UPDATE blocks SET
-- note_id = ...`) against a first draft that only re-materialised NEW,
-- which left the source note stale and silent. Nothing in `Burl::Blocks`
-- moves a block between notes, and that is exactly why the trigger has to
-- cover it -- the guarantee is about the table, not about the API.
CREATE TRIGGER blocks_materialise_au AFTER UPDATE OF text, ordinal, note_id ON blocks
    BEGIN
        UPDATE notes
        SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                    FROM (SELECT text FROM blocks
                          WHERE note_id = OLD.note_id ORDER BY ordinal) b)
        WHERE id = OLD.note_id
          AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id);
        UPDATE notes
        SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                    FROM (SELECT text FROM blocks
                          WHERE note_id = NEW.note_id ORDER BY ordinal) b)
        WHERE id = NEW.note_id
          AND NEW.note_id <> OLD.note_id
          AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id);
    END;

CREATE TRIGGER blocks_materialise_ad AFTER DELETE ON blocks
    WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id)
    BEGIN
        UPDATE notes
        SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                    FROM (SELECT text FROM blocks
                          WHERE note_id = OLD.note_id ORDER BY ordinal) b)
        WHERE id = OLD.note_id;
    END;

-- ---------------------------------------------------------------- links

-- The one relational mechanism: explicit links, tags, and symbolic links
-- all collapse into this table, distinguished only by kind. See
-- docs/design/0002-schema.md for what src_id/dst_id mean per kind.
CREATE TABLE links (
    src_id     INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    dst_id     INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    kind       TEXT NOT NULL CHECK (kind IN ('ref', 'tag', 'symlink')),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (src_id, dst_id, kind),
    CHECK (src_id <> dst_id)
) STRICT;

-- Backlinks and tag membership both query from the dst_id side; the
-- primary key alone (leading on src_id) doesn't serve that.
CREATE INDEX links_dst_id_kind_idx ON links (dst_id, kind);

-- ----------------------------------------------------------- attachments
--
-- Two tiers by size (ADR-0011), both blobs inside the database -- no
-- attachment ever lives outside the .burl file:
--
--   sqlar        -- <= threshold (e.g. 64 MiB): one whole-file blob,
--                    sqlar-compatible, recoverable with zero burl code via
--                    `sqlite3 file.burl -A x` (the stock shell's archive
--                    extractor).
--   files/file_chunks/note_files
--               -- > threshold: chunked, content-hash deduped, no
--                  ~1-2 GiB single-blob ceiling. Recovery needs the
--                  Python snippet in the lean tail's README (no
--                  blob-concat/inflate in stock SQL) -- see ADR-0011.
--   shortcuts   -- a bare external path, no blob at all (myBase's
--                  Alt-drag shortcuts). Unaffected by the pivot.

-- ---- tier 1: small embedded attachments, true sqlar layout
--
-- The stock sqlite3 shell's `.archive`/`-A` extractor (verified empirically
-- against this exact table) requires a real TABLE literally named `sqlar`
-- with a `name TEXT PRIMARY KEY` column -- a same-shaped VIEW is rejected
-- ("database does not contain an 'sqlar' table"). Extra columns beyond the
-- canonical (name, mode, mtime, sz, data) are ignored by the shell and
-- freely usable by burl, which is what makes storing this as burl's actual
-- attachments table -- not a view over a differently-shaped one -- work:
-- `note_id`/`filename` are burl's own columns; `name` is the derived path
-- the CLI extracts to, `notes/<id>/<filename>`, stored (not computed at
-- query time) so it can be the primary key. Folding note_id into the path
-- is necessary because sqlar's namespace is flat and two different notes
-- may share a filename.
CREATE TABLE sqlar (
    name       TEXT PRIMARY KEY,
    note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    filename   TEXT NOT NULL,
    mime_type  TEXT,
    -- Unix mode/mtime, sqlar's own columns. 33188 = 0100644 (regular file,
    -- rw-r--r--).
    mode       INTEGER NOT NULL DEFAULT 33188,
    -- strftime('%s', ...), not the newer unixepoch(): the latter needs
    -- SQLite 3.38+ (2022), and Python's *bundled* sqlite3 -- one of the
    -- "any language" recovery-ladder tools this format exists for -- was
    -- found running 3.37.2 while proving this schema out. strftime('%s')
    -- has worked since SQLite's early history.
    mtime      INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER)),
    -- Original size in bytes. `data` holds zlib-compressed bytes, unless
    -- compression didn't help, in which case sz = length(data) and data is
    -- stored as-is -- the same convention the sqlar CLI extension uses, so
    -- sqlar_uncompress() (built into the stock sqlite3 shell) reads it
    -- without knowing burl exists.
    sz         INTEGER NOT NULL,
    data       BLOB NOT NULL,
    -- SHA-256 of the *uncompressed* bytes, hex, minted at add time by the
    -- same `Digest::SHA256.hexdigest` that fills `files.content_hash`
    -- (schema v20, ADR-0042). It is here rather than computed on demand
    -- because `data` is deflated: a note carrying a 32 MiB attachment --
    -- the largest measured in the wild -- would otherwise inflate 32 MiB
    -- on every body edit, since `Merkle#ensure_hash` runs on every note
    -- mutation. And it hashes the uncompressed bytes rather than `data`
    -- because deflate output is not guaranteed identical across zlib
    -- versions or levels, so two devices holding one file would hash
    -- differently -- a false conflict built into the format through a
    -- field that looks deterministic.
    --
    -- NOT NULL with no default: every row has one, because nothing can
    -- serialise a note whose attachment hash is unknown. `to_v20`
    -- rebuilds the table to fill it rather than adding a nullable
    -- column, which is also what keeps a migrated file textually
    -- identical to a fresh one for `migrate_spec.cr`'s `schema_of`.
    content_hash TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CHECK (sz <= 67108864),
    CHECK (name = 'notes/' || note_id || '/' || filename)
) STRICT;

CREATE INDEX sqlar_note_id_idx ON sqlar (note_id);

-- Covers `Attachments#list`'s tier-1 arm: every column that query selects,
-- in the order it wants them. Not a lookup optimisation -- the index above
-- already answers `WHERE note_id = ?` -- but a *fetch* one, and it is
-- load-bearing rather than tuning.
--
-- A row of this table is mostly `data`, and `created_at` is declared after
-- it. SQLite lays a record's values out in declaration order and reaches an
-- oversized one through a singly-linked chain of overflow pages, so reading
-- any column positioned behind the blob walks that whole chain: listing one
-- 60 MB attachment cost 44 ms -- 264% of a 60 fps frame -- against 5.87 us
-- for a note with none (ticket #65). The query never selects `data`, which
-- is precisely why this went unread for so long: the ticket, its comments
-- and `app_attachments.cr` all argued that not selecting the blob meant not
-- paying for it. Position, not size, is what costs.
--
-- Covering the arm means the row is never visited and the chain never
-- walked. `filename` sits second so rows also arrive in the order the outer
-- `ORDER BY filename` wants, which drops that arm's temp B-tree.
--
-- **`EXPLAIN QUERY PLAN` must report `USING COVERING INDEX`.** Add a column
-- to the SELECT without adding it here and the planner falls back to the
-- table, restoring the 44 ms with every existing test still green --
-- `attachments_spec.cr` asserts the plan itself for that reason.
CREATE INDEX sqlar_list_idx ON sqlar (note_id, filename, mime_type, sz, created_at);

-- A sticker names its picture by content hash (`stamps.image_hash`, plan 1857,
-- ADR-0062). `content_hash` is declared behind `data`, so reading it from
-- the table walks the blob's overflow chain (the cost `sqlar_list_idx`
-- above explains); this index answers "which attachment has these bytes"
-- without visiting a row. `files.content_hash` is UNIQUE and already has one.
CREATE INDEX sqlar_content_hash_idx ON sqlar (content_hash);

-- ---- tier 2: large attachments, chunked + content-hash deduped

CREATE TABLE files (
    id          INTEGER PRIMARY KEY,
    content_hash TEXT NOT NULL UNIQUE,
    name_hint   TEXT NOT NULL,
    mime        TEXT,
    size_raw    INTEGER NOT NULL,
    size_stored INTEGER NOT NULL,
    codec       TEXT NOT NULL DEFAULT 'deflate' CHECK (codec IN ('deflate', 'stored')),
    created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- `size_raw` is this chunk's **original** length -- what `data` inflates
-- to, which for `files.codec = 'deflate'` is recorded nowhere else
-- (ticket #398). Without it `length(data)` is the *stored* length and
-- `files.size_raw` is a whole-file total, so "which chunk holds byte N"
-- could only be answered by inflating every chunk before N and adding up
-- what came out.
--
-- **NULL is a real value here and means "not recorded".** Every row
-- written before #398 has one, and nothing backfills them: a backfill is
-- an UPDATE, an UPDATE rewrites the whole row, and the whole row is a
-- megabyte of `data`. A reader that meets a NULL falls back to
-- `length(data)` when `files.codec` is `'stored'` (where the stored
-- length *is* the original length) and to walking when it is not --
-- `Attachments#chunk_start?` is the one place that decides.
--
-- It sits after `data` because `ALTER TABLE ADD COLUMN` puts it there
-- and a rebuild to move it would rewrite every chunk of every
-- attachment on the disk. Position is why the index below is not
-- tuning: see it.
CREATE TABLE file_chunks (
    file_id  INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
    seq      INTEGER NOT NULL,
    data     BLOB NOT NULL,
    size_raw INTEGER,
    PRIMARY KEY (file_id, seq)
) STRICT;

-- Covers the offset map `Attachments#chunk_start?` builds: `(seq,
-- size_raw)` for one `file_id`, read without visiting a row.
--
-- This is `sqlar_list_idx`'s argument one table over, and it was
-- measured here rather than assumed (#398). A record's values are laid
-- out in declaration order and an oversized one is reached through a
-- chain of overflow pages, so reading a column positioned *behind* the
-- blob walks that chain. Over 300 chunks of 1 MiB, on one machine:
--
--   SELECT sum(seq)           0.17 ms   (the PK autoindex answers it)
--   SELECT sum(length(data))  0.45 ms   (a blob's length is in the
--                                        record header, so no chain)
--   SELECT sum(size_raw)     68    ms   (300 chains walked)
--   ...with this index        0.20 ms
--
-- 340x, for an index that cost 12 KB against 300 MB of chunks. Without
-- it the map would cost roughly what the walk it replaces costs, and the
-- seek would be a lie that every test still passed.
--
-- **`EXPLAIN QUERY PLAN` must report `USING COVERING INDEX`**, for
-- `sqlar_list_idx`'s reason: add a column to that query without adding
-- it here and the planner silently goes back to the table.
-- `attachments_spec.cr` asserts the plan itself.
CREATE INDEX file_chunks_map_idx ON file_chunks (file_id, seq, size_raw);

-- Many-to-many: a file (by content hash) may be attached under more than
-- one note without duplicating its chunks. `role` leaves room for future
-- distinctions (e.g. 'embedded' vs a later 'preview') without a schema
-- change; only 'embedded' is used today.
--
-- `filename` is the name this note shows the file under (v44, #418-b,
-- plan 280): two notes holding the same bytes keep their own names. A
-- note object's `LinkedEntry#name` reads it (ADR-0056). `files.name_hint`
-- stays the file's own name -- the one it was first attached under --
-- for what has no note: handles, rehydration, error messages.
CREATE TABLE note_files (
    note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    file_id    INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
    role       TEXT NOT NULL DEFAULT 'embedded',
    filename   TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (note_id, file_id, role)
) STRICT;

CREATE INDEX note_files_file_id_idx ON note_files (file_id);

-- Port of the Postgres `lo_manage`-equivalent trigger in the previous
-- (Postgres) version of this file: ties a `files` row's lifecycle to
-- whether any `note_files` row still references it, since files are
-- shared by content hash and don't die with any single note. Fires
-- whether the note_files row was removed directly or via notes' own
-- ON DELETE CASCADE -- SQLite fires ordinary AFTER triggers on FK-action
-- deletes the same as explicit ones (unlike the recursive_triggers guard,
-- which only ever concerns a trigger re-entering the table it fired on).
CREATE TRIGGER note_files_gc_delete AFTER DELETE ON note_files BEGIN
    DELETE FROM files
    WHERE id = OLD.file_id
      AND NOT EXISTS (SELECT 1 FROM note_files WHERE file_id = OLD.file_id);
END;

CREATE TRIGGER note_files_gc_update AFTER UPDATE OF file_id ON note_files
    WHEN OLD.file_id IS NOT NEW.file_id
BEGIN
    DELETE FROM files
    WHERE id = OLD.file_id
      AND NOT EXISTS (SELECT 1 FROM note_files WHERE file_id = OLD.file_id);
END;

-- ---- shortcuts: a bare filesystem path, no blob (myBase Alt-drag)

-- `origin` (v33, ADR-0055) names the machine a drain carried the shortcut
-- from, drawn as "on <machine>". NULL on a shortcut attached here. Outside
-- the hash for `external_path`'s reason: it is about a machine, not the
-- notebook. Added by `ALTER`, so nullable and declared last.

CREATE TABLE shortcuts (
    id            INTEGER PRIMARY KEY,
    note_id       INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    filename      TEXT NOT NULL,
    external_path TEXT NOT NULL,
    created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    origin        TEXT
) STRICT;

CREATE INDEX shortcuts_note_id_idx ON shortcuts (note_id);

-- -------------------------------------------------------------- shaders
--
-- ADR-0023 SS1, ticket #121. A note's icon may be a **shader**, and a
-- shader is a row in this file rather than a file on somebody's disk.
--
-- `~/.config/burl` gets nothing, and that is a finding rather than a
-- preference. raylib compiles GLSL at runtime through
-- `LoadShaderFromMemory` and exposes no program-binary call of any kind
-- -- no `glGetProgramBinary`, no SPIR-V, checked across `raylib-cr` and
-- found absent. Even where a driver offers one, a GL program binary is
-- specific to that vendor, driver and version and is explicitly not
-- portable, so it could never travel inside a `.burl` -- which is the one
-- property ADR-0010 exists to protect. There is no compiled artifact to
-- put anywhere, only source, and source belongs in the file that carries
-- the notes.
--
-- **There is no content-hash column, deliberately.** SS2 keys compilation
-- on a content hash so that twenty rows using one icon compile one
-- program, but that hash is derived when the row is read
-- (`Burl::Shader#content_hash`), not stored. Stock `sqlite3` has no
-- `sha256()`, and stock `sqlite3` is exactly who ADR-0011's recovery
-- ladder expects at the bottom of it -- so a stored hash would be a
-- second source of truth that any `UPDATE shaders SET source = ...` typed
-- at the shell leaves stale, and a stale cache key is not a slow icon,
-- it is *the wrong program* served out of a cache that believes it
-- already has this source. Hashing a few kilobytes when the row is loaded
-- is the cheaper side of that trade by a wide margin.
--
-- **`notes.icon` names one of these and there is no foreign key**, which
-- is the decision here worth arguing with. Three reasons, in order of how
-- much they bind:
--
--   1. `notes.icon` is not a shader column. It predates this table --
--      TEXT with a reader and no writer since the first schema -- and
--      ADR-0023 says an icon *can* be a shader, not that it must be one.
--      A foreign key would forbid every icon value that is not a shader
--      name (an emoji, a built-in), and ticket #123, which is what
--      finally writes the column, is where that namespace gets decided.
--   2. Every action the key could take is worse than no key.
--      `ON DELETE SET NULL` would rewrite the user's notes as a side
--      effect of deleting a shader -- and `notes.icon` is inside a note's
--      content hash (it is in `notes_set_updated_at`'s column list and
--      `Burl::MerkleDiff` compares it), so deleting one shader would
--      silently re-hash every note using it and surface on the next sync
--      as an edit nobody made. `RESTRICT` turns "delete this icon" into
--      an error whose only remedy is hunting down every note wearing it.
--   3. A `.burl` whose icon names a shader that is not here must still
--      open, and that needs no new path: SS2 already lands a compile
--      failure, an untrusted file (SS5), a headless run and a missing GL
--      feature on the text marker. An unresolved name is the same
--      fallback reached the same way.
--
-- So resolution is a lookup and not a constraint: `Burl::Shaders#find`
-- returns nil, and the row spells its marker as text exactly as it does
-- today.
CREATE TABLE shaders (
    -- What `notes.icon` names, and what the icon UI lists.
    --
    -- The primary key itself rather than a surrogate `id` beside a UNIQUE
    -- name, because the name is what the reference carries and nothing
    -- anywhere holds a `shaders` rowid: with an integer key, `notes.icon`
    -- would hold a number that means nothing to
    -- `sqlite3 notes.burl 'SELECT icon FROM notes'` and means something
    -- *different* in any other file it was copied into.
    --
    -- The consequence, stated rather than left to be discovered: renaming
    -- a shader orphans every `notes.icon` that named it, and those notes
    -- fall back to the text marker. There is deliberately no `#rename` on
    -- `Burl::Shaders` -- repointing the notes is only possible once #123
    -- has decided how `notes.icon` spells a shader reference, and a
    -- rename that quietly left them behind would be the worse half of
    -- that ambiguity.
    name       TEXT PRIMARY KEY,
    -- GLSL: a **fragment** shader, compiled by
    -- `LoadShaderFromMemory(nil, source)` against raylib's own default
    -- vertex shader (ADR-0023 SS2), with SS3's uniform contract available
    -- to it.
    --
    -- Stored exactly as typed. burl does not rewrite it, does not prepend
    -- a `#version` line and does not validate it here -- `IsShaderValid`
    -- after a real compile is the only judge there is, and its verdict
    -- depends on the driver. That is precisely why this column has no
    -- CHECK: a source *this* machine's GL rejects still has to round-trip
    -- untouched for the machine that wrote it, or a `.burl` stops being
    -- the same file everywhere it goes.
    source     TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- The same shape as `notes_set_updated_at` above, and it stops re-firing
-- itself the same way: `updated_at` is not in the `UPDATE OF` list, so
-- the statement in the body does not match the trigger's own condition.
-- With `recursive_triggers` OFF that would be true anyway, but the column
-- list is what makes it true regardless of the pragma -- see the long
-- comment on `notes_set_updated_at` for how that was re-checked against
-- stock sqlite3 rather than re-reasoned.
--
-- On `source` alone rather than on every column: a rename is a new
-- identity (see `name` above), not a modification of this one, and
-- `created_at` is never written twice.
CREATE TRIGGER shaders_set_updated_at
    AFTER UPDATE OF source ON shaders
    FOR EACH ROW
    BEGIN
        UPDATE shaders SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE name = NEW.name;
    END;

-- ------------------------------------------------------------ bindings
--
-- ADR-0024, slice 7 of #250's plan. A **decoration** is a binding from
-- one named region of burl's own drawing to one shader in the table
-- above: `divider` painted by `grain`, `panel.help.border` painted by
-- `ink`. Nothing here is a *key* binding -- burl's keyboard actions are
-- built in `ui/src/burl_ui/app_actions.cr` and are not stored in a file
-- at all.
--
-- ## The names come from the renderer, and there is no copy of them here
--
-- ADR-0024 SS1: a target id is one of ADR-0013's manifest region names,
-- which `ui/src/burl_ui/regions.cr` promises (`PROMISED`) and which the
-- render rules already assert. There is deliberately **no CHECK, no
-- lookup table and no list of legal names in `backend/`**: this half of
-- burl draws nothing and knows no region, and SS1 rules out a second
-- namespace in so many words -- "two lists of names for the same
-- rectangles, one for tests and one for decoration, is the shape of
-- thing that is consistent for one release".
--
-- The consequence, stated rather than left to be discovered: **a
-- misspelt region is stored and never painted.** SS1 decides that
-- directly -- "an unknown target id is ignored and draws the default" --
-- because a `.burl` decorated by a newer burl, naming a region this
-- build does not have, must still open. The same sentence covers a name
-- this build promises but no frame in a given session draws: the row
-- stays, and those pixels are the undecorated ones. `burl_binding_set`
-- narrows what it can actually check (the *shader*, which is in this
-- file) and says so; see `mcp/tools/bindings.cr`.
--
-- ## One row per region
--
-- `region` is the primary key, so a region wears one shader. ADR-0024
-- binds *a* shader to *a* region throughout, #250's AC 5 spells
-- "undecorated" as unbinding rather than as a disabled row, and a
-- second shader on one region would need a compositing order that the
-- uniform contract (ADR-0024 SS2) does not describe. Binding "none" is
-- `DELETE`, which is why there is no `enabled` column.
--
-- ## No foreign key to `shaders`
--
-- The three arguments the `shaders` comment above makes for `notes.icon`
-- carrying none are the same three here, and the second is stronger:
--
--   1. Resolution is a lookup and not a constraint. `Burl::Shaders#find`
--      returns nil and the region draws undecorated, which is the
--      fallback a compile failure, an untrusted file (ADR-0023 SS5) and
--      a headless run already land on.
--   2. `Burl::Shaders#delete` is undone by writing the source back under
--      the same name, and `burl_shader_delete` hands the caller that
--      source for exactly this reason. `ON DELETE CASCADE` would take
--      the bindings with it and leave the undo incomplete; `ON DELETE
--      RESTRICT` would make deleting a shader fail on a decoration the
--      caller was never shown.
--   3. A theme (ADR-0024 SS5) dissolves into this file as sources *and*
--      bindings. A constraint would impose an order on those two writes
--      that nothing else does.
--
-- ## Outside the merkle tree, and that is the decision rather than the default
--
-- `file_settings` is a database-level fact that *does* sync -- one
-- object of kind `settings` hung in front of the root's note children
-- (ADR-0040). This table is a database-level fact that does not, exactly
-- like `shaders`, and it is worth the paragraph because the precedent
-- exists on both sides:
--
--   - The shader a binding names is not in the tree either. A synced
--     binding would arrive naming code the other side does not have and
--     paint nothing, which is a root hash moving for no pixels.
--   - ADR-0024 SS5 already rules the transport. A theme is bindings plus
--     the sources they name, exported as a bundle and dissolved on
--     import; a merkle drain carrying bindings as well would be a second
--     transport for one thing, which is SS5's own argument against
--     storing a theme object -- "the file would have to say which one
--     wins".
--   - SS5's arrival prompt ("N shaders paint the chrome") is a trust
--     decision a person makes. A drain that decorated a peer's chrome in
--     silence would route executable content around it, and ADR-0023 SS5
--     is that a `.burl` does not run its shaders because it has them.
--
-- Joining the tree later is ADR-0040's move again, one more object kind
-- under a root tag bump. Leaving it later is a hash break. The
-- reversible direction is the one taken.
--
-- The cost, measured on a fresh `sqlite3` database built from this file
-- rather than inferred: **69 pages before, 72 after** at page_size 4096.
-- Two of the three are the table's own root page and its
-- `sqlite_autoindex`, exactly as `shaders` cost them.
--
-- **The third is a page boundary, and the prose in the statement below
-- is what crosses it.** SQLite stores a `CREATE` statement's text
-- *verbatim* in `sqlite_schema`, comments included -- this table's
-- stored DDL is 895 bytes, of which the ten `--` lines inside it are
-- most -- and it is the total that decides which page `sqlite_schema`
-- ends on. Four variants of this file, each built and counted:
--
--     as below (comments + trigger)   72
--     comments removed, trigger kept  71
--     trigger removed, comments kept  72
--     both removed                    71
--
-- So it is the comments, not the trigger. An earlier draft of this
-- paragraph said the opposite, and was measured honestly against a
-- draft of the table that had no comments in it -- where the trigger
-- *was* the lever, 71 without and 72 with. The number survived the
-- table it was true of. The general form is the one to carry: **on a
-- boundary, every contributor is "the cause" and none of them is**;
-- ask which page the total lands on, not which clause to blame.
--
-- Two consequences worth stating rather than discovering. Dropping the
-- timestamps and the trigger does **not** make this two pages -- that
-- variant is 72 as well, and it was measured after this paragraph was
-- corrected rather than assumed from it. They are kept for a reason of
-- their own: a theme import (SS5) writes this table and `shaders`
-- together, and an author asking when a file was decorated should get
-- the same answer from both halves. And moving this prose above the
-- statement would buy a page and cost a re-recording of all 507 render
-- goldens, because the footer paints the file's size in every frame --
-- which is not a trade worth making for 4 KB, and is why the comments
-- stay where a reader of the column will meet them.
CREATE TABLE bindings (
    -- The region name, unvalidated and uninterpreted here: see above.
    -- The primary key itself rather than a surrogate id beside a UNIQUE,
    -- for `shaders.name`'s reason one table up -- the name is what the
    -- reference carries, and `sqlite3 notes.burl 'SELECT * FROM
    -- bindings'` should read as prose at the bottom of ADR-0011's
    -- recovery ladder.
    region     TEXT PRIMARY KEY,
    -- A `shaders.name`. No foreign key, deliberately (above), so this
    -- may name a shader that is not in this file -- which is what a
    -- shader deleted and not yet put back looks like, and is a state
    -- the file tolerates by design rather than a corruption.
    shader     TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- `shaders_set_updated_at`'s shape, and it stops re-firing itself the
-- same way: `updated_at` is not in the `UPDATE OF` list, so the
-- statement in the body does not match the trigger's own condition.
--
-- On `shader` alone rather than on every column, for the reason the
-- shader trigger is on `source` alone: `region` is the identity, so
-- changing it is a different binding rather than a modification of this
-- one, and `created_at` is never written twice.
CREATE TRIGGER bindings_set_updated_at
    AFTER UPDATE OF shader ON bindings
    FOR EACH ROW
    BEGIN
        UPDATE bindings SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE region = NEW.region;
    END;

-- ------------------------------------------- content-addressed objects
--
-- The Merkle store (ADR-0016 part 5 and its 2026-08-15 addendum, ticket
-- #45). `Burl::Merkle` (backend/src/burl/merkle.cr) owns every one of
-- these tables and is the only thing allowed to write them.
--
-- Change tracking is content hashes rather than bookkeeping: a note is
-- serialised to a byte string that includes its children's hashes, and
-- that string is stored under the SHA-256 of itself. One mechanism then
-- supplies change detection, the fork point, the three-way merge base,
-- history, and tombstones -- with a common ancestor, "present in base,
-- absent in mine" is a delete. That is git's model, and it is what
-- ADR-0016's first-draft per-device counters, per-peer watermarks and
-- tombstone table were replaced by.
--
-- This generalises `files` above, which has been content-hash addressed,
-- chunked and deduped since ADR-0011 -- including its GC-by-reference
-- triggers, which are the working precedent for the collector here.

-- Immutable, append-only, deduped by construction.
--
-- **`hash` is the SHA-256 of the object's PREIMAGE, which since
-- `burl-note-v5` is not the same thing as `body`** (#542). The preimage
-- is `body`, then every object hash this object names, in `seq` order
-- out of `object_edges`, each framed as a hex netstring. `Merkle::Blob.of`
-- is the only thing that composes it. The hash still covers every block
-- and every child, so two notes with different blocks still hash
-- differently -- what changed is where those hashes are *kept*, not
-- whether they are hashed.
--
-- `hash` is a 32-byte BLOB rather than 64 hex characters, here and in
-- every other table that holds one (#542, decision 1). Hex is still the
-- wire and display form; `Merkle.bin`/`Merkle.hex` are the boundary.
--
-- `body` is TEXT rather than BLOB deliberately, and v5 made that
-- argument stronger rather than weaker. Everything in it came out of
-- TEXT columns, the framing around it is ASCII, and ADR-0011's recovery
-- ladder is worth more than the type purity -- `SELECT body FROM
-- objects` in stock sqlite3 shows a readable note, where a BLOB would
-- show hex. **Putting 32-byte hashes inline would have forced this
-- column to BLOB and destroyed that; taking them out entirely leaves
-- the body as prose.** It is also what lets `Merkle#tag_mismatches`
-- read the tag with `substr`/`instr` in SQL.
CREATE TABLE objects (
    hash BLOB PRIMARY KEY,
    -- `'block'` joined the set with `burl-note-v2` (ADR-0016 part 3,
    -- ticket #40). A note object stops carrying its body and carries its
    -- blocks' hashes instead, so the *text* has to live somewhere in the
    -- store or history and the three-way merge base would hold no words
    -- at all. Block objects are tiny and dedupe hard: editing one line of
    -- a thousand-line note adds one ~60-byte object, where before it
    -- added a fresh copy of the whole body.
    --
    -- `'settings'` joined with `burl-tree-v2` (ADR-0040, ticket #49):
    -- the file's pinned settings as one object, named by the root in a
    -- field of its own rather than among its note children. The first
    -- object kind that is not a note, a block, or the root over them,
    -- and the reason it is one object rather than a field per key is
    -- the same reason a note's blocks are: the root hashes one child
    -- hash, and the diff descends into it only when that hash differs.
    --
    -- `'guidance'` joined with `burl-note-v7` (#525): a note's guidance
    -- as one object, named by that *note* through a marker in its body
    -- and the first of its edges rather than among its blocks or
    -- children -- `'settings'`' trick above, one level down. Its
    -- members are ordinary `'block'` objects, which is what buys it the
    -- three-way line merge a scalar field could not have.
    kind TEXT NOT NULL CHECK (kind IN ('note', 'root', 'block', 'settings', 'guidance', 'annotations', 'annotation')),
    -- The **byte** length of `body`, stored: the same denormalisation
    -- `files.size_raw` above already makes, for a sharper reason.
    --
    -- Bytes, not `LENGTH(body)`, which SQLite defines as *characters* for
    -- a TEXT value. The two differ for any note containing a non-ASCII
    -- character, and the question this column answers is how much space
    -- the store occupies in the file.
    --
    -- `Database#needs_compaction?` runs on every autosave tick and has to
    -- know how much of this table is garbage. Summing `LENGTH(body)`
    -- means reading every body: measured at 87 ms over a 26k-object store
    -- (~20 MB), which is five dropped frames. Summing this column through
    -- the index below never touches a body and answers the same question
    -- in 3.9 ms. Both numbers are from `backend/db/merkle_perf_bench.cr`.
    size INTEGER NOT NULL,
    body TEXT NOT NULL
) STRICT;

-- Exists solely so `SUM(size)` is an index-only scan. Without it the sum
-- walks the table and reads every body, which is the 87 ms above.
CREATE INDEX objects_size_idx ON objects (size);

-- Parent hash -> child hashes, in the order the parent hashed them. For a
-- note that is its blocks first, then its child notes: GC only asks what
-- is reachable, so one flat ordered list serves both and the note object
-- itself is what keeps the two apart when something needs to read them.
--
-- **Since `burl-note-v5` this is the ONLY copy, and that is #542** --
-- the note object used to carry the same list inline as hex netstrings,
-- which was 97.6% of its bytes. What the body keeps is the two counts
-- that partition this list: the first N edges are blocks, the next M
-- are child notes. The body is the schema for this table; `objects.kind`
-- is an index and deliberately not the schema, because `Import.apply!`
-- copies `kind` verbatim out of a received file while the body is
-- covered by the hash the object is stored under.
--
-- The property that made the list live here in the first place is
-- untouched and is the reason the copy that survived is this one:
-- **garbage collection must never have to parse an object**. A collector
-- that understood `burl-note-v1` in order
-- to free a `burl-note-v1` object would stop working the day the
-- serialisation gained a version 2, with the old objects still in the
-- file. Reachability is one recursive CTE over this table instead.
--
-- That day arrived with ticket #40, and the design held: `burl-note-v2`
-- objects sit beside the `burl-note-v1` objects a migrated file already
-- had, the v1 ones are unreachable the moment the tree is rehashed, and
-- `#gc!` frees them without ever having been taught to read one.
--
-- It arrived a second time with ticket #169 (`extension` joins the hash,
-- v2 becomes `burl-note-v3`), and held again without a line of the
-- collector changing. A property that survives one version bump might be
-- luck; the second one is the argument. It arrived a third time with
-- #542, where the serialisation change was precisely "the collector's
-- copy becomes the only copy" -- and `REACHABLE_CTE` did not change by
-- a character.
--
-- No foreign key on `child_hash`, unlike `parent_hash`. The collector
-- deletes the whole unreachable set in one statement, and an FK on the
-- child would make the *order* rows happen to be visited inside that
-- statement load-bearing.
--
-- `WITHOUT ROWID` (#447): the primary key is `(parent_hash, seq)`
-- already, so without this clause SQLite keeps that pair twice --
-- once as the table's own rowid-indexed storage, once again as
-- `sqlite_autoindex_object_edges_1`. `WITHOUT ROWID` makes the primary
-- key *be* the table and the second B-tree stops existing. Measured
-- on 178,212 real rows: 42.1 MB -> 29.0 MB, -31% -- object_edges plus
-- its index was 64% of the file this was measured on.
--
-- Safe because nothing constrains the layout from outside: no other
-- table has a foreign key to `object_edges` (checked -- it is the only
-- line in this file naming it), and nothing in `backend/src` reads its
-- rowid, which a `WITHOUT ROWID` table does not have. `migrate.cr`'s
-- `#to_v17` carries this same clause into every existing `.burl`.
CREATE TABLE object_edges (
    parent_hash BLOB NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
    seq         INTEGER NOT NULL,
    child_hash  BLOB NOT NULL,
    PRIMARY KEY (parent_hash, seq)
) STRICT, WITHOUT ROWID;

-- The live tree's current hash for each note: the working state, not
-- history. Dies with its note, the same way every other per-note row
-- here does.
--
-- A separate table rather than a column on `notes` for two reasons that
-- both matter: `notes` is read positionally by `Note.from_result_set`
-- and `Notes::RETURNING_NOTE` (see the comments up there), and a hash is
-- *derived* state that has no business travelling inside the struct the
-- UI passes around.
CREATE TABLE note_hashes (
    note_id INTEGER PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
    hash    BLOB NOT NULL REFERENCES objects(hash)
) STRICT;

-- The GC root set, and the only thing that keeps an object alive.
--
-- A row is one concept -- a name that pins a whole tree against
-- collection -- and rows differ only in *lifecycle*, which is what
-- `kind` spells out (ADR-0026):
--
--   'live'    -- the current tree. `Burl::Merkle` maintains it on every
--                write, replaces it in place, and never retires it. The
--                partial unique index below says "exactly one" in the
--                schema rather than in prose.
--   'pin'     -- a sync fork point (ADR-0016 part 6, ticket #149):
--                where this database and a published copy last agreed.
--                Created by publication, advanced and retired by the
--                apply that consumes it -- so a 'pin' with no live
--                import is a *checkable* leak, not a mystery.
--   'history' -- a retention snapshot (ticket #153): the tree as it
--                stood immediately before a destructive write. Created
--                by `Merkle#retain!`, pruned by policy inside
--                `Database#compact!`, and the only reason a deleted
--                note is recoverable at all.
--
-- Garbage collection deliberately knows none of this: `REACHABLE_CTE`
-- walks from every row whatever its kind, because an object nothing
-- names is garbage by definition and that definition must not grow
-- cases. What it *did* have to grow is a second table of roots: an
-- unresolved `merge_conflicts` row names three objects from outside the
-- graph, and this table was never holding `mine_hash` (ticket #361), so
-- the walk starts from those rows too. Still a root set rather than a
-- special case -- the rows are read the same way whatever they mean.
-- `reason` is a human-facing annotation for 'history' rows
-- ("delete <stable id>", "revert to <name>"); it binds nothing.
--
-- The foreign key is a safety net with teeth: it makes deleting an
-- object a named root still points at fail loudly instead of leaving a
-- root hash with nothing under it. The provenance tables below carry
-- root hashes too and deliberately do *not* get this foreign key --
-- they record what happened, and must not stop `gc!` freeing a tree
-- whose pin was legitimately retired. `merge_conflicts` keeps that
-- freedom and needs it: a *resolved* row's hashes must be collectable,
-- which is exactly what makes `resolved_at` the queue's retirement
-- (ticket #361). Its unresolved rows are roots by being walked, not by
-- being referenced.
-- `kind = 'checkpoint'` (ADR-0026's proposed fourth kind, ticket #195):
-- named on every save that moves the live root, unlike `'pin'` and
-- `'history'` which are opt-in to an action (copy-out, a destructive
-- write). Thinned by `Merkle#prune_checkpoints!` into three tiers
-- instead of expired outright -- see that method and `Database`'s
-- `CHECKPOINT_*` constants for the bounds.
CREATE TABLE merkle_roots (
    name       TEXT PRIMARY KEY,
    hash       BLOB NOT NULL REFERENCES objects(hash),
    kind       TEXT NOT NULL DEFAULT 'pin'
               CHECK (kind IN ('live', 'pin', 'history', 'checkpoint')),
    reason     TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

CREATE UNIQUE INDEX merkle_roots_one_live ON merkle_roots (kind) WHERE kind = 'live';

-- ------------------------------------------------- reintegration (#149)
--
-- Provenance for draining an offline copy back into this file -- one
-- design with the `kind` column above, shipped in the same version bump
-- on purpose (ADR-0026). The code that writes these arrives with ticket
-- #149; until then the tables are empty and cost nothing.
--
-- One row per publication, written into *both* files by
-- `publish_copy_to`: the travelled copy's row is marked `is_copy`, and
-- that mark is what proves a file is a published copy rather than a
-- live database -- nothing else in a `.burl` says which it is. The home
-- side's row is authoritative for consumption: `consumed_at` and
-- `consumed_root` record the version a drain took, and a copy is pinned
-- to that version rather than spent -- draining the same file again
-- finds nothing to do, draining *newer* work from the same lineage is
-- allowed, and a file whose claimed lineage does not chain from its
-- consumed root is refused.
--
-- `holder` (v37, ADR-0059 section 6) is who a served fork was made for: the
-- admitted signer's root fingerprint, the literal `code` for a caller
-- admitted by a code, NULL for a fork a person made and for every row
-- written before v37. `Fork.retire!` refuses a retire by another holder.
CREATE TABLE published_copies (
    copy_id       TEXT PRIMARY KEY,
    fork_root     BLOB NOT NULL,
    is_copy       INTEGER NOT NULL DEFAULT 0 CHECK (is_copy IN (0, 1)),
    consumed_at   TEXT,
    consumed_root BLOB,
    created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    holder        TEXT
) STRICT;

-- Which notebook this is, for links and for nothing else (ADR-0059, plan
-- 1629 D12 and D13): minted once, 16 random bytes in lowercase hex, when a
-- notebook is created or first migrated to v37. A `cp`, a snapshot and a
-- published copy carry the file and so the id; a fork is given its home's
-- explicitly (`Fork.write!`); a drain never touches it, because it is in
-- no table `Import.union_identity!` unions. It is outside the Merkle tree,
-- so it moves no hash and decides nothing about what can merge or relate
-- (ADR-0034 section 2 stays the only rule for that).
--
-- One page: `WITHOUT ROWID`, keyed on the singleton column, so SQLite makes
-- no autoindex for it. Every notebook size the render goldens draw moves
-- with the pages the schema takes (v36 added 8.0 KB to every footer), so
-- the id costs one page and not three.
CREATE TABLE notebook_identity (
    one INTEGER NOT NULL PRIMARY KEY DEFAULT 1 CHECK (one = 1),
    id  TEXT NOT NULL CHECK (length(id) = 32)
) STRICT, WITHOUT ROWID;

-- One row per drain event. Lineage, version and import event are three
-- different things (two copies published from one byte-identical state
-- are still two copies), which is why this exists separately from
-- `published_copies` and why a root hash alone could never carry the
-- identity. `copy_id` is nullable with `source_kind` saying why: a git
-- merge driver hands over base/ours/theirs as files that never went
-- through `publish_copy_to`, and none of the consumed-copy rules apply
-- to them (ADR-0026).
--
-- `copy_id` is not a foreign key, since v30 (BUG FORGETFK). A drain's
-- record outlives the copy record it names: `forget` deletes the
-- `published_copies` row, and the drain still says which copy it came
-- from, which is what `audit-drains` prints. Under the key, forget
-- failed on every copy that had been drained.
--
-- One import id names everything an import did -- its fork point, its
-- pre-import 'history' root, and every conflict it queued -- which is
-- exactly the handle a revert needs.
--
-- **An import is also a proposal, since v31** (ADR-0054). `state` is
-- `open` while some of its contested items wait, `accepted` or `declined`
-- once each is answered, and `superseded` when a newer drain from the
-- same copy replaced it, which `superseded_by` names. A finished drain
-- with no state becomes `open` if a row it queued is still unanswered and
-- `accepted` otherwise (Paul, REVIEW 1070 Q2): a finishing drain writes
-- that rule, and every open writes it into a drain from before v31 or
-- from an older build that drained into a v31 file without knowing the
-- column (v1.69.0 does). So NULL is a drain that never finished, or the
-- dry run's mirror row, which is never read. Both were added by `ALTER`,
-- so they are nullable and declared last, where `ALTER TABLE ADD COLUMN`
-- splices a column.
--
-- `carried_attachments` (v33, ADR-0055) is 1 on a drain that carried
-- attachments. A tree a drain consumed without that mark is an
-- attachment-blind base: the drain dropped the attachments it listed, so
-- a later drain from it moves none of them by absence alone. Every row
-- before v33 is 0, which is the point.
--
-- `skipped_attachments` (v33) names, as a JSON array of [note stable id,
-- filename] pairs, the attachments an older drain skipped that this drain
-- left on one side only. Only those are protected from a move by absence
-- (Paul, 2026-11-04, "Narrow it"); every other attachment syncs. NULL
-- when there are none.
CREATE TABLE imports (
    import_id       TEXT PRIMARY KEY,
    source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
    copy_id         TEXT,
    fork_root       BLOB NOT NULL,
    theirs_root     BLOB NOT NULL,
    pre_import_root BLOB NOT NULL,
    merged_root     BLOB,
    started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    finished_at     TEXT,
    state           TEXT CHECK (state IN ('open', 'accepted', 'declined', 'superseded')),
    superseded_by   TEXT REFERENCES imports(import_id),
    carried_attachments INTEGER NOT NULL DEFAULT 0 CHECK (carried_attachments IN (0, 1)),
    skipped_attachments TEXT,
    source_name     TEXT,
    applied_notes   INTEGER,
    applied_blocks  INTEGER
) STRICT;

-- The conflict queue: a conflict never blocks a merge (ADR-0016 §6) --
-- it lands here, every side stays reachable because an unresolved row
-- here is itself a garbage-collection root (ticket #361), and burl
-- resolves it later. This line used to credit "the import's pins", which
-- covered base and theirs and left `mine_hash` alive by accident until
-- retention expired.
--
-- Keyed on (import, block) and never UNIQUE on the block alone: a
-- second import while conflicts are pending simply queues more, and two
-- conflicts on one block are two entries a resolver can only tell apart
-- because each carries its provenance. Sides are object hashes into the
-- store, not text -- the store is content-addressed and already holds
-- them; a text copy would be a second, unhashed truth. Per-block
-- resolution order is ascending `id` (insertion order), which keeps an
-- older entry's `mine_hash` describing text that is actually there.
--
-- **Since v31 the key is (import, block, cell)**, as the unique index
-- `merge_conflicts_one_per_cell` (TABLE-RESOLVE, plan 1009). `cell` is a
-- table cell's index in its row, and NULL is a whole line. The index
-- reads `IFNULL(cell, -1)` because SQLite counts two NULLs as distinct:
-- keyed on `cell` itself, one import could queue a whole line twice, and
-- `Import#insert_conflicts`' `INSERT OR IGNORE` would stop ignoring the
-- second. An index rather than the table's UNIQUE because a table
-- constraint cannot hold an expression.
--
-- **Who answered a row, and how to undo it** (ADR-0054). `decided_by` is
-- `person`, `agent` (an MCP tool), or the policy that settled it
-- (`sender_wins`, `home_wins`, `primary`); NULL while the row is open,
-- and on every row answered before v31, since nothing recorded who.
-- `undo_root` names the `history:` root taken just before the answer,
-- so undoing it is one revert. It is a root's name, not a hash, so it is
-- TEXT and is not one of `.hash_columns_are_binary?`'s columns.
--
-- **`kind` is NULL for the two rows this table always held**: a line,
-- and a note field, told apart by `block_stable_id = note_stable_id`
-- (`Pending#scalar?`), for the reason `block_set` has two values and not
-- three. It names only the shapes ADR-0054 adds to the queue: `order`
-- (lines reordered on both sides), `delete` (a deletion against an edit)
-- and `archived_edit` (an edit to a note archived at home, #538).
-- `attachment` (v33, ADR-0055) is both sides changing one attachment, and
-- the `attachment` column names its file. Its three hashes are note
-- objects and its `block_stable_id` is derived from the note and the
-- filename, so `Pending` reads it by `kind`, never by the id rule.
--
-- `block_set` names which block set `block_stable_id` belongs to --
-- `'body'` or `'guidance'` (#525). A guidance line and a body block are
-- both `BLOCK_TAG` objects, so `objects.kind` cannot tell them apart and
-- `Import.assert_conflict_kinds!` finds either row well-formed. Getting
-- it wrong is therefore not a malformed row but a broken resolver:
-- `Conflicts.resolve!` wrote through `Blocks#set_text`, which is
-- `blocks` only, so a misrouted row raises on Theirs, raises on Edited
-- and silently succeeds on Mine.
--
-- The two values are `Merkle::Diff.differing_fields`' own names for this
-- distinction, and `Import::Pass`' set constants carry the same two
-- strings -- one vocabulary in three places rather than a third spelling
-- invented here.
--
-- **Two values and not three.** A note-scalar row belongs to no block
-- set and carries `'body'` inertly; what tells it apart is
-- `block_stable_id = note_stable_id`, which is where `Pending#scalar?`
-- already reads the answer, and a third value would be a second spelling
-- of that. `Pending#guidance?` carries the `scalar?`-first order so that
-- no reader has to remember it.
--
-- `block_set` was declared last, after `created_at` and before the
-- UNIQUE v31 removed, because that is where `ALTER TABLE ADD COLUMN`
-- splices a column (measured on sqlite
-- 3.53.3: after the final column definition, not before the closing
-- paren) and `migrate_spec`'s `should_match_a_fresh_schema` compares the
-- stored DDL without reordering it.
--
-- **This rationale is up here rather than beside the column because
-- SQLite stores a CREATE statement's text verbatim, comments included.**
-- Measured: the same paragraphs inside the parens grew `sqlite_schema`
-- by 1439 bytes and took a fresh database from 65 pages to 66 -- and the
-- render fixtures paint their own file size in the window title, so it
-- would have turned every size-painting scenario red for a comment. Up
-- here it costs 92 bytes and no page at all.
CREATE TABLE merge_conflicts (
    id              INTEGER PRIMARY KEY,
    import_id       TEXT NOT NULL REFERENCES imports(import_id) ON DELETE CASCADE,
    note_stable_id  TEXT NOT NULL,
    block_stable_id TEXT NOT NULL,
    base_hash       BLOB,
    mine_hash       BLOB,
    theirs_hash     BLOB NOT NULL,
    resolved_at     TEXT,
    resolution      TEXT,
    created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    block_set       TEXT NOT NULL DEFAULT 'body' CHECK (block_set IN ('body', 'guidance')),
    cell            INTEGER CHECK (cell >= 0),
    kind            TEXT CHECK (kind IN ('order', 'delete', 'archived_edit', 'attachment')),
    decided_by      TEXT CHECK (decided_by IN ('person', 'agent', 'sender_wins', 'home_wins', 'primary')),
    undo_root       TEXT,
    attachment      TEXT
) STRICT;

CREATE UNIQUE INDEX merge_conflicts_one_per_cell
    ON merge_conflicts (import_id, block_stable_id, IFNULL(cell, -1));

-- Who sends drains, and what they may settle without a person (ADR-0054,
-- plan 280 MR-TRUST; Paul, REVIEW 1035 Q8). One row per sender, keyed by
-- the token a drain carries: the lineage `copy_id` until plan 411's keys
-- sign it or replace it. It is not security: anyone holding a copy holds
-- its token. `alias` is the name Paul gives it ("my laptop").
--
-- `policy` decides a contested item on arrival: `guarded` (the default)
-- leaves every one for a person, `sender_wins` and `home_wins` take one
-- side, and `primary` takes the side of the sender marked `is_primary`
-- whenever it is one of the two. None orders anything by time: the
-- Product rule that nothing depends on two clocks agreeing stands, so
-- "most recent writer" is not a value. Only a trusted sender may hold a
-- policy other than `guarded` or be primary, which the table's CHECK
-- says, so no code path can give a stranger the power to settle. At
-- most one sender is primary (`senders_one_primary`).
--
-- **It travels in the file only** (Paul, REVIEW 1071: *"In the file
-- only"*). A whole copy (a published copy, Save As, `snapshot`) carries
-- it, and it is in the merkle hash nowhere, so a drain never changes who
-- this notebook trusts. The primary mark is a column here rather than a
-- portable file setting because a file setting is hashed and drains: it
-- would have come home with a drain while the policies never do.
CREATE TABLE senders (
    token      TEXT PRIMARY KEY,
    alias      TEXT,
    trusted    INTEGER NOT NULL DEFAULT 0 CHECK (trusted IN (0, 1)),
    policy     TEXT NOT NULL DEFAULT 'guarded'
               CHECK (policy IN ('guarded', 'sender_wins', 'home_wins', 'primary')),
    is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CHECK (trusted = 1 OR (policy = 'guarded' AND is_primary = 0))
) STRICT;

CREATE UNIQUE INDEX senders_one_primary ON senders (is_primary) WHERE is_primary = 1;

-- ------------------------------------------ identity (plan 411, v32)
--
-- Who wrote what, and the keys that prove it (SLICE ID1, note 1101). Six
-- tables of statements. Each row is a fact somebody made once, so a row
-- is never updated, and the same row arriving twice is one row.
--
-- **Each table's key is the whole statement**, every column but the
-- timestamp: a signature and a public key are inside the key, never
-- beside it. Keyed on a name alone, the first copy to drain a row with
-- that name would decide it for good, and a junk row from any copy,
-- a stranger's included, would keep the true one out of this file
-- forever (burl-support's break pass, Y1). So two rows can share a
-- name, and a reader keeps only those that verify. **A reader also
-- checks a public key against its fingerprint before using it**,
-- because nothing here does.
--
-- **Outside the merkle hash, all six.** Two authors writing the same
-- text must hash the same, or a drain stops being content-addressed
-- (plan 183's Q14 rule, kept by note 419).
--
-- **They travel by union.** A copy carries them whole. A drain adds the
-- copy's rows to home's with `INSERT OR IGNORE`, in the drain's own
-- transaction (`Import.union_identity!`). A fork carries every
-- key, certificate and cross-signature, and only the attributions of
-- the lines it carries (`Fork.copy_identity`). Each statement takes
-- effect wherever it arrives (Product guidance, *Everyone else is
-- offline*).
--
-- **No foreign keys between them.** The halves of a link arrive in
-- whatever order the copies meet. So a reader checks a signature when
-- it uses a row, never when the row arrives, and a drain checks none.
--
-- **Storing a row trusts nobody.** A machine is trusted when it is
-- cross-signed with this one, and that needs this machine's own half,
-- signed by its own root, which no copy can forge. So a cross-signature
-- arriving in a drain is stored and changes nothing in `senders` (Paul,
-- REVIEW 1102 question 1: *"Just the link"*). Linked trust is computed
-- from these rows and never stored in `senders.trusted`.
--
-- Fingerprints are TEXT in whatever spelling ID1-ROOT picks; nothing
-- here parses them.

-- One row per write transaction that wrote lines: who wrote them and,
-- once identity is on, one signature over the transaction's
-- `line_attributions` rows (one signature per write transaction, not one
-- per line). An unsigned write, such as an agent with no `--as` (Paul,
-- REVIEW 1097 item 2), has neither a fingerprint nor a signature, and
-- the first CHECK refuses a write with only one of the two. `client` is
-- what made the write (burl-ui, the CLI, burl-mcp, or a drain) and `host`
-- the machine. A reader needs both, and not only the author: they tell a
-- person's write from an agent's, and name an unsigned one, as in "burl-mcp
-- on lenovo" (burl-coordinator's ruling for ID1-NAMES' frames). The key is an
-- index rather than a PRIMARY KEY because two of its columns can be
-- NULL, and SQLite counts two NULLs as distinct: `IFNULL` makes an
-- unsigned write that arrives twice one row. The second CHECK keeps ''
-- and x'', the index's stand-ins for NULL, out of the table; otherwise a
-- planted ('', x'') write would take an honest unsigned write's key and
-- keep it out (burl-support's re-pass, Z1). It is a CHECK of its own
-- because a NULL `length(signature)` would make one combined expression
-- NULL, and SQLite passes a CHECK that is NULL.
CREATE TABLE attribution_writes (
    write_id        TEXT NOT NULL,
    author          TEXT NOT NULL,
    client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
    host            TEXT NOT NULL CHECK (host <> ''),
    key_fingerprint TEXT,
    signature       BLOB,
    at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CHECK ((key_fingerprint IS NULL) = (signature IS NULL)),
    CHECK (key_fingerprint IS NULL OR (key_fingerprint <> '' AND length(signature) > 0))
) STRICT;

CREATE UNIQUE INDEX attribution_writes_one_statement
    ON attribution_writes (write_id, author, client, host, IFNULL(key_fingerprint, ''), IFNULL(signature, x''));

-- Who wrote a line's content. Keyed by the line, the content's block
-- hash, a sequence number and the write, not by the hash alone: a line
-- that goes A to B to A under two authors keeps both A rows, at seq 0
-- and seq 1 (note 419's trap). `seq` counts on one machine only, so two
-- machines giving one line the same text both write seq 0; the write in
-- the key keeps both authors when they meet.
--
-- `arrival` (v40) is the order rows reached this file: a write appends its
-- rows, and a drain or a fork appends theirs in the order they arrived
-- there. The author card names the writer whose row arrived last (Paul,
-- 2026-11-06: "You first, else last arrived"). It is the rowid, named as an
-- INTEGER PRIMARY KEY so VACUUM keeps it, which SQLite does not promise for
-- a table without one. It never travels (`Migrate::LOCAL_COLUMNS`): each
-- file numbers the rows it is given as they land. The old key stays as a
-- UNIQUE constraint, the same index.
CREATE TABLE line_attributions (
    arrival        INTEGER PRIMARY KEY,
    line_stable_id TEXT NOT NULL,
    content_hash   BLOB NOT NULL CHECK (length(content_hash) = 32),
    seq            INTEGER NOT NULL CHECK (seq >= 0),
    write_id       TEXT NOT NULL,
    UNIQUE (line_stable_id, content_hash, seq, write_id)
) STRICT;

-- The public half of each machine root and agent alias: an Ed25519 key,
-- 32 raw bytes. burl never stores a private half in the notebook.
CREATE TABLE identity_keys (
    fingerprint TEXT NOT NULL,
    public_key  BLOB NOT NULL CHECK (length(public_key) = 32),
    name        TEXT NOT NULL,
    kind        TEXT NOT NULL CHECK (kind IN ('root', 'alias')),
    created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (fingerprint, public_key, name, kind)
) STRICT;

-- A root's signature over (alias public key, alias name, root
-- fingerprint), so an agent's writes prove which machine stands behind
-- them (ID1-ALIAS).
CREATE TABLE alias_certificates (
    alias_fingerprint TEXT NOT NULL,
    root_fingerprint  TEXT NOT NULL,
    alias_name        TEXT NOT NULL,
    signature         BLOB NOT NULL,
    created_at        TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (alias_fingerprint, root_fingerprint, alias_name, signature)
) STRICT;

-- One machine root's signature over another's fingerprint, saying "same
-- person". A link is complete when both directions are here (ID1-LINK).
CREATE TABLE cross_signatures (
    signer_fingerprint TEXT NOT NULL,
    signed_fingerprint TEXT NOT NULL,
    signature          BLOB NOT NULL,
    created_at         TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (signer_fingerprint, signed_fingerprint, signature),
    CHECK (signer_fingerprint <> signed_fingerprint)
) STRICT;

-- A key's signature over a tree root. A copy signs the root it is
-- published at, so a drain can name its sender as a key (ID1-SENDER
-- uses this table and adds no schema of its own). A fork carries none:
-- home's roots are not the fork's tree.
CREATE TABLE root_signatures (
    root_hash       BLOB NOT NULL CHECK (length(root_hash) = 32),
    key_fingerprint TEXT NOT NULL,
    signature       BLOB NOT NULL,
    created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (root_hash, key_fingerprint, signature)
) STRICT;

-- One machine root's signed statement that another's key is ended (F4b,
-- note 1862). It counts when its revoker holds a complete pair in
-- `cross_signatures` with the key it names; a row that does not verify, or
-- whose revoker has no pair, is skipped when read, as a junk half is. No
-- notebook column: the notebook id is inside what is signed.
CREATE TABLE key_revocations (
    revoker_fingerprint TEXT NOT NULL,
    revoked_fingerprint TEXT NOT NULL,
    signature           BLOB NOT NULL CHECK (length(signature) = 64),
    created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (revoker_fingerprint, revoked_fingerprint, signature),
    CHECK (revoker_fingerprint <> revoked_fingerprint)
) STRICT;

-- One machine root's signed statement of how far it trusts another key
-- (plan 411, REVIEW 2187). For another person's key, `level` is 'verified'
-- (their writes show as theirs) or 'trusted' (their guidance edits count
-- and their shaders run), and 'none' takes either back. For one of your
-- agent aliases it is 'guidance' (the alias's guidance edits count) or
-- 'none'. Rows are kept, never overwritten, so a drain carries every
-- change. Among the rows that count for one subject, the highest `counter`
-- wins, and a tie goes to the lower level; a signer writes one above the
-- highest it has seen for that subject, so no clock is read. A row counts
-- when its signature verifies against its signer's key, the signer is this
-- machine or one linked with it, and the signer's key is not ended. No
-- notebook column: the notebook id is inside what is signed.
CREATE TABLE trust_records (
    signer_fingerprint  TEXT NOT NULL,
    subject_fingerprint TEXT NOT NULL,
    level               TEXT NOT NULL CHECK (level IN ('none', 'verified', 'trusted', 'guidance')),
    counter             INTEGER NOT NULL CHECK (counter >= 1),
    signature           BLOB NOT NULL CHECK (length(signature) = 64),
    created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (signer_fingerprint, subject_fingerprint, level, counter, signature),
    CHECK (signer_fingerprint <> subject_fingerprint)
) STRICT;

-- Who wrote one exact guidance text of one note (plan 411, REVIEW 2187,
-- GUIDE-SIGN): `guidance_hash` is the text's Merkle hash, as
-- `guidance_acceptance` keys it. Named like `attribution_writes`, so the
-- accept bar can name an unsigned writer ("burl-mcp on lenovo changed
-- ..."), and signed when the writer signs: guidance whose exact text a key
-- whose guidance counts has signed is accepted without a press. Unsigned
-- is `''` and `x''` rather than NULL, so the primary key alone refuses a
-- duplicate. New and empty at v40; GUIDE-SIGN writes and reads it.
--
-- `counter` (v45; plan 2542, REVIEW 2559 item 7) is the order of a note's
-- signed writes: a signed row takes one above the note's highest, the
-- counter is in what the key signs, and only the rows at the highest can
-- put a text in force. It is in the primary key, so the same key signing
-- the same text again is a new row. 0 on an unsigned row and on every row
-- signed before v45, which is read under the statement of that time.
-- A removal's row holds `GuidanceWrites::REMOVED` as its hash.
--
-- **Written without indentation, and that is measured.** A file stores
-- this text as written. Indented and aligned as the other tables are, it
-- is 52 bytes longer, `sqlite_schema` takes one more page, and a new
-- file is 4096 bytes larger, which is the size every render golden's
-- footer shows. At 730 bytes a new file is the size it was at v44
-- (120 pages for the stripped schema, measured with sqlite3).
CREATE TABLE guidance_writes (
note_stable_id TEXT NOT NULL,
guidance_hash BLOB NOT NULL CHECK (length(guidance_hash) = 32),
author TEXT NOT NULL,
client TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
host TEXT NOT NULL CHECK (host <> ''),
key_fingerprint TEXT NOT NULL DEFAULT '',
signature BLOB NOT NULL DEFAULT x'',
at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
counter INTEGER NOT NULL DEFAULT 0 CHECK (counter >= 0),
PRIMARY KEY (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, counter),
CHECK ((key_fingerprint = '') = (length(signature) = 0)),
CHECK (key_fingerprint = '' OR length(signature) = 64),
CHECK (key_fingerprint <> '' OR counter = 0)
) STRICT;

-- Who wrote one exact shader source (plan 411, REVIEW 2247, SHADER-TRUST):
-- `source_hash` is `Shader#content_hash`, the SHA-256 of the source, so the
-- row names the code and not the name: a fork's `<name>-fork` copy (plan
-- 1857 FORKDECOR) keeps its signature. Shaped like `guidance_writes`.
-- Signed when the writer signs ("burl shader v1"): a source whose exact
-- bytes are signed by a key whose shaders count here draws without the
-- offer. Unsigned is `''` and `x''`, never NULL. New and empty at v41.
CREATE TABLE shader_writes (
    source_hash     BLOB NOT NULL CHECK (length(source_hash) = 32),
    author          TEXT NOT NULL,
    client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
    host            TEXT NOT NULL CHECK (host <> ''),
    key_fingerprint TEXT NOT NULL DEFAULT '',
    signature       BLOB NOT NULL DEFAULT x'',
    at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (source_hash, author, client, host, key_fingerprint, signature),
    CHECK ((key_fingerprint = '') = (length(signature) = 0)),
    CHECK (key_fingerprint = '' OR length(signature) = 64)
) STRICT;

-- One run of one occurrence of a scheduled recipe (plan 430, slice 6,
-- ADR-0061). The occurrence is (`recipe_stable_id`, `scheduled_for`), the
-- scheduled local time written without a zone, `2026-11-26T07:00`; a run is
-- that occurrence on one `device`. Two machines that both ran an occurrence
-- while apart leave two rows, and a drain adds the other's by set union
-- (`Migrate::IDENTITY_KEYS`); the occurrence is done when any row exists.
-- `ran_at` is that machine's clock, for display only: nothing orders by it.
-- `recipe_hash` is the text and reach it ran under (`Acceptance`'s
-- fingerprint). `detail` is JSON: what a run wrote, or why it skipped or
-- failed. Outside the hash.
CREATE TABLE recipe_runs (
    recipe_stable_id TEXT NOT NULL,
    scheduled_for    TEXT NOT NULL,
    device           TEXT NOT NULL,
    outcome          TEXT NOT NULL CHECK (outcome IN ('ran', 'skipped', 'failed')),
    ran_at           TEXT NOT NULL,
    recipe_hash      BLOB NOT NULL,
    detail           TEXT NOT NULL DEFAULT '{}',
    PRIMARY KEY (recipe_stable_id, scheduled_for, device)
) STRICT;

-- A stamp (plan 1857, ADR-0062, design F): a shader or a picture pinned to a
-- spot on a note's page, not to a line. `x` and `y` are its top-left corner in
-- the note's content space, in eighths of a cell (a cell is 22 px), from the
-- top-left of the note's content: the same space in every format, because
-- every note body is drawn by one function. A row is immutable, because a
-- drain unions identity rows and only inserts (`Migrate::IDENTITY_KEYS`: one
-- row per `stable_id`). Moving a stamp adds a row for the same `lineage`; the
-- stamp is drawn from the newest row of its lineage (by `at`, then
-- `stable_id`), unless the lineage is in `stamp_removals`. No row names a
-- block, so no edit of the text can orphan a stamp. Outside the hash, so a
-- note revert neither removes nor restores a stamp.
--
-- A sticker may carry a picture and a caption (Paul, 2026-11-26): `image_hash`
-- is the SHA-256 of an attachment's bytes, the same hex `sqlar.content_hash`
-- and `files.content_hash` hold, so a rename of the attachment or a sync
-- cannot break the reference, and a sticker whose picture has not arrived
-- (or was deleted) draws without it. No foreign key, as `shader` has none.
-- `caption` is a short line (1 to 60 characters) burl draws with its own font.
CREATE TABLE stamps (
    stable_id       TEXT NOT NULL,
    lineage         TEXT NOT NULL,
    note_stable_id  TEXT NOT NULL,
    shader          TEXT NOT NULL,
    animation       TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
    x               INTEGER NOT NULL CHECK (x >= 0),
    y               INTEGER NOT NULL CHECK (y >= 0),
    size_cells      INTEGER NOT NULL DEFAULT 2 CHECK (size_cells >= 1),
    image_hash      TEXT CHECK (image_hash IS NULL OR length(image_hash) = 64),
    caption         TEXT CHECK (caption IS NULL OR length(caption) BETWEEN 1 AND 60),
    at              TEXT NOT NULL,
    PRIMARY KEY (stable_id)
) STRICT;

CREATE INDEX stamps_note_idx ON stamps (note_stable_id);

-- A stamp removed: one row per lineage, because the union only inserts. It
-- hides every row of the stamp, so removing it and then undoing an edit of
-- its line does not bring it back.
CREATE TABLE stamp_removals (
    lineage TEXT NOT NULL,
    at      TEXT NOT NULL,
    PRIMARY KEY (lineage)
) STRICT;

-- ------------------------------------------------- sync peers (plan 247, B)
--
-- A diff sync between this file and another machine sends only what the
-- other side lacks. What it lacks is worked out from the roots both sides
-- held when their last sync completed, because everything reachable from a
-- root both held is shared. These two tables are that record, one per peer
-- and scope: `peer` is the other side's key fingerprint, and `scope` is the
-- stable id of the note a fork projects onto, or '' for the whole tree (a
-- desk or Mac snapshot). `sync_id` names the last completed sync, the same
-- on both sides, so a sync that one side finished and the other did not is
-- visible.
--
-- `sync_peer_roots` lists the roots the peer held at that sync, by name. A
-- side offers a peer only the roots it holds that are not listed, so a root
-- the peer has since thinned is never pushed back to it (Paul, 2026-11-28:
-- each side keeps its own cascade). A root thinned here leaves its row
-- behind, which is harmless: nothing offers a root this file no longer holds.
--
-- Local to this file and never carried: a fork starts with none, and a drain
-- does not union them (they are not identity tables). Outside the hash.
CREATE TABLE sync_peers (
    peer      TEXT NOT NULL,
    scope     TEXT NOT NULL,
    sync_id   TEXT NOT NULL,
    synced_at TEXT NOT NULL,
    PRIMARY KEY (peer, scope)
) STRICT, WITHOUT ROWID;

CREATE TABLE sync_peer_roots (
    peer      TEXT NOT NULL,
    scope     TEXT NOT NULL,
    root_name TEXT NOT NULL,
    PRIMARY KEY (peer, scope, root_name),
    FOREIGN KEY (peer, scope) REFERENCES sync_peers (peer, scope) ON DELETE CASCADE
) STRICT, WITHOUT ROWID;

-- ------------------------------------------ delta edges (ADR-0063)
--
-- A note version can store its child list as a delta against an older
-- version of the same note instead of in full. The delta's rows in
-- `object_edges` are its base, at `seq = -1`, and each child it adds, at
-- that operation's index. Its `COPY` operations are here, at their own
-- indices: `len` consecutive entries of the base's list, from `base_seq`.
-- So `object_edges` alone is no longer an object's child list:
-- `Merkle#edges_of` rebuilds it, and nothing else reads rows as a list.
-- A recursive walk over `object_edges` still reaches everything a list
-- holds, through the base, so garbage collection reads only that table.
--
-- Outside the hash: an object hashes over its full list, however it is
-- stored, so two files may store one hash in different forms. Dies with
-- its object, as `object_edges` does.
CREATE TABLE edge_copies (
    parent_hash BLOB NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
    seq         INTEGER NOT NULL,
    base_seq    INTEGER NOT NULL,
    len         INTEGER NOT NULL,
    PRIMARY KEY (parent_hash, seq)
) STRICT, WITHOUT ROWID;

-- ------------------------------------------ live-write conflicts (#338)
--
-- The *other* kind of conflict, and it is deliberately not the table
-- above. `merge_conflicts` is drain-shaped: every row names an import to
-- reference and three hashes already in the object store, which that row
-- then keeps there by being a GC root while it is unresolved (#361). A
-- collision between two people writing this file at the same moment --
-- somebody typing while ADR-0015's assistant writes the same line -- has
-- none of those. `Blocks#merge_buffer` said exactly that in a comment
-- for two releases and resolved such a collision by writing *both*
-- versions of the line into the body, silently and permanently, which is
-- what #338 was filed about.
--
-- One row per incoming version a merge could not take.
--
-- **`mine` is not a column.** It is `blocks.text` under
-- `block_stable_id`, read live, for the reason the queue above stores
-- hashes rather than text: the line goes on being edited while the row
-- sits here, and a copy taken at queue time would slowly stop describing
-- anything. What *is* stored as text is `theirs`, and that is the cost
-- #338 accepts out loud rather than overlooking. The incoming version
-- was never in the object store to begin with -- the merge that rejected
-- it wrote nothing and pinned nothing -- so this table is the only place
-- in this database that text exists. Losing the table loses it from this
-- file. These rows want the durability care the notes themselves get.
--
-- **Anchored on `block_stable_id`, never on a line number.** A row here
-- outlives the session that made it and will certainly outlive some
-- insertion above it; a `{note_id, line}` address goes stale the moment
-- that happens, silently, which burl already learned on the task path.
-- `Blocks` keeps the anchor true through a re-mint -- `#replace_all`
-- gives a changed line a new identity in the same slot, and the anchor
-- follows it -- and every read here INNER JOINs `blocks`, so a row whose
-- line has genuinely been deleted stops being pending: the question it
-- was asking is about a line that no longer exists.
-- `Burl::WriteConflicts.sweep!` stamps those `'stranded'` rather than
-- leaving them to accumulate unanswerable.
--
-- **No UNIQUE on the block, and that is the N-way generalisation.** Two
-- assistants and the owner is *three* versions of one line, not two, and
-- "keep mine / keep theirs" has no meaning against three theirs. So a
-- line carries a numbered *list*: every unresolved row sharing a
-- `block_stable_id`, ordered by `id`, is version 1..N beside the body's
-- own version 0. Resolving is per line rather than per row -- the chosen
-- row is stamped with what was done to it and its siblings are stamped
-- `'superseded'`, because one decision answered all of them and a queue
-- that re-asked the others would be asking about a line that has since
-- moved.
--
-- No `import_id`, and no foreign key to `notes` or `blocks` -- matching
-- `merge_conflicts.block_stable_id`, which has none either. A cascade
-- would be wrong twice over: `Blocks#reconcile` deletes and re-inserts a
-- demoted block under the *same* stable id, so `ON DELETE CASCADE` would
-- silently take the rows with it, and silent loss of somebody's text is
-- the exact failure this table exists to end.
--
-- **`origin` is the attribution, and it is a column on purpose.** The
-- owner's requirement on #338 is "as long as I know who is mine and what
-- is theirs I don't care who keeps the id" -- so which side owns a
-- block's `stable_id` after a collision is explicitly *not* the record
-- of who wrote what, and nothing here reads it as one. ADR-0016's
-- identity rule stands untouched; provenance is written down instead.
--
-- Two values, because there are two ways a version arrives at a
-- collision and a person can act on the difference:
--
--   * `'submitted'` -- it came in on the write being merged. Somebody
--     else is holding this note right now (ADR-0015's assistant, the
--     CLI, another burl) and sent this line while the owner had their
--     own version on screen.
--   * `'stored'` -- it was already in `blocks` when the owner's own
--     editor flushed over it. Somebody else's work, saved into this file
--     earlier, that the flush would otherwise have overwritten.
--
-- Both are "theirs" to the person deciding; `blocks.text` is always
-- mine, which is what the body holding the screen's version buys. What
-- the column adds is *when and how* theirs got here, which is most of
-- what makes an unfamiliar line explicable rather than alarming.
CREATE TABLE write_conflicts (
    id INTEGER PRIMARY KEY,
    note_stable_id TEXT NOT NULL,
    block_stable_id TEXT NOT NULL,
    base_text TEXT,
    theirs_text TEXT NOT NULL,
    origin TEXT NOT NULL DEFAULT 'submitted'
                    CHECK (origin IN ('submitted', 'stored')),
    resolved_at TEXT,
    resolution TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- The gutter asks "does this line carry a conflict" for every visible
-- line of the open note, every frame, and the footer asks "how many are
-- there in this file" every frame. Both are answered out of this partial
-- index without ever touching a resolved row.
CREATE INDEX write_conflicts_unresolved
    ON write_conflicts (block_stable_id, id) WHERE resolved_at IS NULL;

-- --------------------------------------------- the personal dictionary
--
-- The words this file's prose is allowed to use (ADR-0022, ticket #116).
-- Fed to `Hunspell_add` when the spellchecker opens, so a word somebody
-- added here stops being a squiggle.
--
-- **In the file rather than in `settings.json`**, which is the whole
-- decision. ADR-0010 makes a `.burl` one portable file you can mail to
-- somebody, and the words that make *your* notes spell-clean are part of
-- what those notes mean -- a file mailed on carries the reason its own
-- jargon is not misspelled. It also sidesteps the macOS config-dir gap
-- burl's settings file has and this does not (HANDOFF.md: burl uses XDG
-- where macOS wants `~/Library`).
--
-- `COLLATE NOCASE` on the primary key, and it is the case decision
-- rather than tidiness. `Burl::UI::Spell.emit_word` never offers an
-- all-capitals word (an acronym is not a typo) nor one with a capital
-- after the first letter (that is an identifier), so every word that can
-- reach this table is "lowercase, possibly with an initial capital" --
-- which makes the whole case question a single bit. Storing 'Burl' and
-- 'burl' as two rows would answer that bit twice; NOCASE keeps the
-- first spelling somebody added and treats the other as already known.
--
-- The *other* half of the same decision is not here, because it cannot
-- be: hunspell accepts the capitalised form of a lowercase entry and
-- **not** the lowercase form of a capitalised one (measured -- see
-- `Checker#learn`). So the loader adds the stored word and its
-- lowercasing, and this column keeps what was typed.
--
-- No language column. Which dictionary burl loads is still not a
-- setting (ADR-0022's "English only, to start"), and a personal
-- dictionary is mostly proper nouns and jargon, which do not belong to
-- one language the way a word list does. If a language ever becomes a
-- setting, that is the point at which these rows might need to say
-- which one they were added under -- and not before, since a column
-- with one possible value records nothing.
--
-- **Outside the Merkle tree, deliberately and settled, and therefore
-- outside sync.** `Merkle.serialize_note` hashes notes; these words
-- belong to the database rather than to any note, so there is nowhere
-- in `burl-note-v3` for them to go and adding a word moves no hash. A
-- published copy carries the words it forked with (it is a copy of the
-- whole file); words added on either side afterwards do not travel
-- through a drain.
--
-- That was filed as #253 and **closed won't-fix** rather than deferred.
-- ADR-0016's 2026-08-25 addendum is the decision;
-- `backend/src/burl/merkle.cr` carries the short version beside the
-- format tags, which is where somebody asking "why does my table move
-- no hash" will actually be standing.
--
-- It is *not* the same shape as `icon` before ADR-0016's v2, nor as
-- attachments still (#60): both of those are a note's field or are
-- keyed on a note, so they join by being named and bumping the tag.
-- This is the only database-level authored table in the schema, so it
-- would need a second child kind under the forest root -- a new object
-- kind for a population of one -- in exchange for a gap whose whole
-- cost is a red squiggle under a correctly-spelled word.
CREATE TABLE dictionary (
    word       TEXT PRIMARY KEY COLLATE NOCASE,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- ------------------------------------------------- per-file settings
--
-- The settings somebody pinned *for this file* (ADR-0040, ticket #49):
-- a font size, a wrap column, a tab width that this notebook should
-- open with wherever it opens. `settings.json` in the per-user config
-- directory is where a preference that follows the *person* lives, and
-- it is untouched; a key here wins over it, and a key nobody pinned is
-- not here at all, so the chain `file > settings.json > default` costs
-- nothing to anyone who never pins.
--
-- **Only `key` and `value` are in the Merkle hash.** `updated_at` and
-- `device` are last-writer-wins evidence, outside it, exactly as
-- `notes.updated_at` sits outside `Merkle.serialize_note`: two files
-- whose pins agree have equal settings objects whenever and however
-- each side arrived at them, and the two columns are consulted only
-- when both sides changed one key from the same base to different
-- values (ADR-0040 §6). A pin removed is a row deleted, and the fork
-- base makes that a tombstone-free delete on a drain.
--
-- No CHECK on `key`, on `notes.view`'s reasoning two screens up: a key
-- a newer burl writes must not stop an older one *opening* the file.
-- The set this build will write is `Burl::FileSettings::PORTABLE_KEYS`;
-- a key outside it is preserved through every drain and ignored by
-- every reader. Nothing observed about a person's behaviour -- pane
-- widths, recent paths, frame rates -- is ever written here (ADR-0040
-- §1's boundary clause), and nothing secret ever is: credentials and
-- this device's identity have no table in the file at all, which is
-- what makes the split hard to get wrong rather than a flag to forget.
--
-- `value` is the JSON scalar `settings.json` would hold for the same
-- key, as text, so the two ends of the precedence chain compare like
-- with like.
CREATE TABLE file_settings (
    key        TEXT PRIMARY KEY,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    device     TEXT NOT NULL
) STRICT;

-- ------------------------------------------------------------ guidance
--
-- #525.
--
-- A note's guidance for a model: the cascading `CLAUDE.md` idea, stored
-- as an object of its own kind hung off the note by a named field
-- (`burl-note-v7`'s guidance marker and first edge), never as a child note.
--
-- **Not a note, and that is a security decision rather than a tidiness
-- one.** A guidance note would be a tree node with the full MCP write
-- surface on it -- rename, move, icon, format, children -- so an agent
-- working from the tool schemas alone could reshape the thing holding
-- the instructions it is about to follow, without doing anything the
-- schemas call wrong. Paul ruled on exactly that, 2026-09-12.
--
-- **Deliberately `blocks`' shape to the column, `rich_spans` included.**
-- Nothing writes guidance spans yet and the UI is outside this slice. The
-- column is here because the question this shape had to answer is *can a second
-- block-structured thing merge*, and `Import`'s block merge has four
-- text tiers and a rich-spans carve-out above them. A row that could not
-- carry a span would route around that carve-out and answer a narrower
-- question while looking like it had answered this one.
--
-- `stable_id` is UNIQUE across the file for `blocks.stable_id`'s reason,
-- and `Checkout` restores these in the same two-phase delete-then-insert
-- it already uses there, for the same reason: a line that moved between
-- two rewritten notes would collide with its old row.
CREATE TABLE guidance_blocks (
    id INTEGER PRIMARY KEY,
    note_id INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    ordinal TEXT NOT NULL,
    text TEXT NOT NULL DEFAULT '',
    rich_spans TEXT,
    stable_id TEXT NOT NULL UNIQUE,
    UNIQUE (note_id, ordinal)
) STRICT;


-- -------------------------------------------- guidance acceptance (#525)
--
-- Which guidance THIS MACHINE has agreed to follow. Guidance is
-- instructions a model will act on, so it is inert until a person says
-- otherwise, and this table is that saying.
--
-- **Keyed by the guidance's CONTENT HASH, not by a boolean.** Any edit
-- to a note's guidance changes the hash, so the stored hash stops
-- matching and the guidance is unaccepted again with no invalidation
-- step for anyone to forget. Re-arming is the default rather than a
-- thing that has to work.
--
-- **Keyed by (note, hash) rather than by hash alone, and that is the
-- fail-closed choice.** A guidance object carries no note id -- see
-- `Merkle.serialize_guidance` -- so two notes whose guidance reads the
-- same SHARE one object. Keying on the hash alone would mean accepting
-- "always use tabs" on one note silently accepted the identical text
-- everywhere it appears in the tree.
--
-- **`device` is why acceptance does not travel.** A published copy is a
-- `VACUUM INTO` of the whole file, so these rows do travel physically
-- -- and arrive INERT, because every read scopes to
-- `DeviceId.current` and no row matches. Withholding the text is what
-- happens when nothing matches, so the default on another machine is
-- the safe one rather than a guard somebody has to remember. Nothing
-- strips this table on publish and nothing needs to.
--
-- **No foreign key to `objects(hash)`, deliberately.** Once guidance
-- moves on, the accepted object becomes collectable; an FK would
-- either pin it for ever or delete the record. The record's job is to
-- say what a person agreed to, which outlives the bytes they agreed to.
-- Since v45 the hash a row names is a root for collection
-- (`Merkle::REACHABLE_CTE`), so the text this machine last accepted can
-- still be shown when its guidance is removed. A row can also name
-- `GuidanceWrites::REMOVED`: this machine accepted a removal.
--
-- `at_counter` (v45) is the note's highest `guidance_writes.counter` when
-- the press was made, so a press has a place among the signed writes.
-- NULL for a press from before v45, which is older than every signature.
--
-- `signature` (v46) is this computer's host key over what the row says
-- (`AcceptSignature`). A row counts only when it verifies. NULL on a row
-- from before v46, which counts for nothing. `recipe_acceptance` carries
-- the same. The CHECK lets NULL through, as every CHECK does.
--
-- **The columns of this table, `recipe_acceptance`, `guidance_blocks` and
-- `write_conflicts` are not aligned**, and that is on purpose. SQLite
-- stores each statement's text with its spaces, these four share one
-- page of a new file's schema, and aligned they pushed that file one
-- page larger at v46 (`database_spec.cr` holds the size).
CREATE TABLE guidance_acceptance (
    note_stable_id TEXT NOT NULL,
    device TEXT NOT NULL,
    guidance_hash BLOB NOT NULL,
    accepted_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    at_counter INTEGER,
    signature BLOB CHECK (length(signature) = 64),
    PRIMARY KEY (note_stable_id, device)
) STRICT;

-- ------------------------------------------- recipe acceptance (plan 430)
--
-- Which recipe text this machine has accepted to run (Paul, 2026-10-11:
-- a recipe runs only once accepted "per machine, as guidance is").
-- `guidance_acceptance`'s shape and its travel rule: keyed by the note's
-- stable id, outside the merkle hash, carried by every copy and merged by
-- no drain. `recipe_hash` is the recipe's text with its links resolved to
-- note identity, so a rename that only rewrites links keeps it (Paul,
-- 2026-10-15). No foreign key, for `guidance_acceptance`'s reason.
CREATE TABLE recipe_acceptance (
    note_stable_id TEXT NOT NULL,
    device TEXT NOT NULL,
    recipe_hash BLOB NOT NULL,
    accepted_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    -- The verb notes the recipe reaches, at any depth, each stable id to
    -- the hash it was accepted at (JSON); NULL on a v34 row (v35).
    reach TEXT,
    signature BLOB CHECK (length(signature) = 64),
    PRIMARY KEY (note_stable_id, device)
) STRICT;

-- ------------------------------------------- note seen (ADR-0053, plan 409)
--
-- What this machine last looked at in a note: the note's content hash
-- when the selection left it, so "what changed since you looked" can be
-- read off the object store (`Notes#blocks_at`). One row per note per
-- device (`DeviceId.current`), written only while the file's
-- `changes_enable` setting is on. `guidance_acceptance`'s shape and its
-- travel rule: keyed by the note's stable id, outside the merkle hash,
-- carried by every copy and merged by no drain, so each machine's rows
-- describe that machine alone.
--
-- **No foreign key to `objects(hash)`**, for `guidance_acceptance`'s
-- reason: a compaction may free the version a row names, and then the
-- row means "no marks until the next look" (ADR-0053 §7) rather than
-- pinning the version or losing the row.
--
-- **One row per device is not a note**: `note_stable_id` =
-- `~seen-catch-up-1 (not a note)` (`Seen::CATCH_UP_MARK`), with an empty
-- `seen_hash`, says the device has caught up with REVIEW 1135 item 4, so a
-- note with no row reads as created since you looked (ADR-0053 §5,
-- amended 2026-11-05). A row rather than a schema step, so older builds
-- still open the file; it joins no `notes` row, being no stable id.
CREATE TABLE note_seen (
    note_stable_id TEXT NOT NULL,
    device         TEXT NOT NULL,
    seen_hash      BLOB NOT NULL,
    seen_at        TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (note_stable_id, device)
) STRICT;

-- Which switch-on this machine's `note_seen` rows belong to (ADR-0053 §5,
-- Paul's Q11 (b)): `changes_enable`'s row as this device last adopted it,
-- its `updated_at` and the device that wrote it. A switch that arrives on
-- by a drain, an import or a checkout carries another row, and this one
-- then differs -- compared for equality, never ordered, so no clock on
-- either machine decides it (burl-fb) -- and the device records every
-- note as seen, then, as turning it on here does (Q6 (b)). `note_seen`'s
-- travel rule: in every copy, merged by no drain.
CREATE TABLE note_seen_baseline (
    device TEXT NOT NULL PRIMARY KEY,
    switch TEXT NOT NULL
) STRICT, WITHOUT ROWID;

-- ------------------------------------------------- guidance stop (#525)
--
-- A note that declares the cascade stops at it: its subtree gets its own
-- rules without inheriting the tree's. Paul's decided text -- "a note
-- can declare that the cascade stops there".
--
-- Presence is the flag; there is no `stopped` column to read as false.
--
-- **Deliberately OUTSIDE the merkle hash**, which means it does not
-- travel on a drain. That is the fail-safe direction and it is the
-- reason: a stop REMOVES outer guidance, so a stop that failed to
-- arrive leaves the receiving side with MORE guidance -- including the
-- prohibitions the outer levels carry -- rather than less. A whole-file
-- publish does carry it, since that copies every table; a drain does
-- not, and the asymmetry errs safe in both directions.
--
-- Setting one is a CLI verb and never an MCP tool, for
-- `Guidance`'s reason: an agent that can declare a stop can cut off the
-- prohibition above it, which is the write-surface attack that made a
-- guidance OBJECT the shape rather than a child note.
CREATE TABLE guidance_stops (
    note_stable_id TEXT PRIMARY KEY,
    set_at         TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;

-- --------------------------------------------------------- annotations
--
-- ADR-0052, plan 185 slice 1. A remark written against one line of a
-- note: `text`, `author` (`DeviceId.current`), `at`, and `line_text`,
-- the line as it read when the remark was written -- captured once by
-- `Annotations#annotate` and never updated, so a retired remark still
-- says what it was about.
--
-- **It travels.** A note with annotations serialises as `burl-note-v8`
-- and names one `'annotations'` object of `'annotation'` members, which
-- hash every column here except `id`, `note_stable_id` (the note that
-- names the object carries it) and `retired_at`. A note with none stays
-- `burl-note-v7` byte for byte -- the coordinator's ruling, so that no
-- unannotated note rehashes and v7 history stays revertable.
--
-- **`retired_at` is local and outside the hash.** Two copies noticing a
-- line had gone at different moments must not conflict over when. The
-- triggers below set and clear it; a drained row computes its own.
--
-- **Keyed by `note_stable_id` with no foreign key, on purpose.**
-- `guidance_blocks`' `ON DELETE CASCADE` would DELETE a note's remarks
-- with the note, and undo would bring the note back without them --
-- against Paul's ruling that a remark is retired, never deleted. Without
-- it, the note's blocks cascade, the retire trigger fires, and
-- `Blocks#restore_all` re-inserting them revives every remark. The cost:
-- a note deleted for good leaves retired rows nothing shows (plan 185's
-- backlog has the sweep).
--
-- `stable_id` is the remark's own identity, so two remarks on one line
-- are two rows and both survive a drain.
CREATE TABLE annotations (
    id             INTEGER PRIMARY KEY,
    stable_id      TEXT NOT NULL UNIQUE,
    note_stable_id TEXT NOT NULL,
    line_stable_id TEXT NOT NULL,
    author         TEXT NOT NULL,
    at             TEXT NOT NULL,
    line_text      TEXT NOT NULL,
    text           TEXT NOT NULL,
    retired_at     TEXT,
    removed        INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0, 1)),
    removed_seq    INTEGER NOT NULL DEFAULT 0 CHECK (removed_seq >= 0),
    removed_at     TEXT
) STRICT;

CREATE INDEX annotations_note_idx ON annotations (note_stable_id);

-- What every trigger below probes, once per changed block row.
CREATE INDEX annotations_line_idx ON annotations (line_stable_id);

-- Retire, follow and revive are triggers rather than calls, and the
-- count is the argument (ADR-0052 decision 3): `DELETE FROM blocks`
-- appears at nine sites and `WriteConflicts.sweep!` is called from three
-- of them. The re-mint, by contrast, is one statement
-- (`Blocks#replace_all`), which is why an `UPDATE OF stable_id` is
-- exactly "the line was re-minted". `blocks_materialise_*` above is the
-- precedent: the guarantee is about the table, not about the API.
--
-- **Follow** (Paul, 2026-10-05, as `WriteConflicts.retarget!` follows).
-- Only a live remark moves; a retired one is a record of the line it was
-- on, `retarget!`'s rule.
CREATE TRIGGER annotations_follow_au AFTER UPDATE OF stable_id ON blocks
    BEGIN
        UPDATE annotations SET line_stable_id = NEW.stable_id
        WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
    END;

-- **Retire** (ruling D). Fires for every delete path, the note cascade
-- included.
CREATE TRIGGER annotations_retire_ad AFTER DELETE ON blocks
    BEGIN
        UPDATE annotations SET retired_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
    END;

-- **Revive**: a line back under its own id -- undo's `restore_all`, or
-- a reconcile deleting and re-inserting one id inside a transaction.
CREATE TRIGGER annotations_revive_ai AFTER INSERT ON blocks
    BEGIN
        UPDATE annotations SET retired_at = NULL
        WHERE line_stable_id = NEW.stable_id AND retired_at IS NOT NULL;
    END;

-- **The delete guard** (ADR-0052, the coordinator's A1). An OLDER
-- build cannot read a `burl-note-v8` note or an annotation object, and
-- its open-time `drop_superseded_objects!` sweeps whatever it cannot
-- read -- together with every checkpoint and history root naming it.
-- Measured against 1.59.0 on a bare open: a file whose live tree was all
-- v7 but whose history held v8 lost 4 objects, a checkpoint and a
-- history root. Its future check reads only live notes and the live
-- root, and a live root in a newer tag is dropped before that check
-- runs, so nothing hashed can make it back away.
--
-- What an older build DOES run is a trigger stored in the file. This
-- one aborts any delete of those objects unless a row is in
-- `object_delete_allowed`, and the older build's migration rolls back:
-- it refuses to open the file, and nothing is lost. This build's two
-- collectors (`Merkle#gc!`, `#squash_note!`) put a row in and take it out
-- inside their own transaction, so an empty table -- the state any crash
-- rolls back to -- is the guarded one.
CREATE TABLE object_delete_allowed (
    id INTEGER PRIMARY KEY
) STRICT;

CREATE TRIGGER objects_keep_annotated BEFORE DELETE ON objects
    WHEN (OLD.kind IN ('annotations', 'annotation')
          OR substr(OLD.body, 1, 16) IN ('12:burl-note-v8,', '12:burl-note-v9,')
          OR substr(OLD.body, 1, 17) IN ('13:burl-note-v10,', '13:burl-note-v11,', '13:burl-note-v12,',
                                         '13:burl-note-v13,', '13:burl-note-v14,'))
     AND NOT EXISTS (SELECT 1 FROM object_delete_allowed)
    BEGIN
        SELECT RAISE(ABORT, 'burl: this file holds history written by a NEWER burl than this one; upgrade burl to open it');
    END;
-- ------------------------------------------- note log (ADR-0067, plan 285)
--
-- A note's history on this machine: one row per change this machine's own
-- writers made, read by Restore (a deleted note's old place) and by the
-- history view. Outside the hash, never drained or synced, and every copy
-- of the file starts without it (`Database#write_polyglot_copy`,
-- `SqlExport`). A change a drain, a sync, a checkout or a fork applied is
-- not logged.
--
-- `seq` is the rowid. Retention removes the oldest rows, so the newest
-- `seq` stays and a number is not reused; no AUTOINCREMENT, whose
-- `sqlite_sequence` would cost every notebook a page.
-- `note` is a `stable_id`, so a row outlives the note's row. `version` is
-- the note object's hash after the change, NULL for `purge` and on every
-- row of a note purged since; it is a root for garbage collection
-- (`Merkle::REACHABLE_CTE`). `from_parent` (a `stable_id`, NULL for the
-- top) and `from_sort_key` are where a `move` or a `delete` took the note
-- from. `by` is NULL for the person at this machine, and
-- `mcp:<client name>` for burl-mcp. `via` is NULL for a change its writer
-- made directly, and `'log'` for one a burl replayed from the write log
-- (ADR-0070, v42): `at` and `by` are then the entry's, so History shows
-- who wrote it and when, and that it arrived late. It is the last column
-- because v42 adds it with `ALTER TABLE`, which puts it there.
--
-- All eight kinds are declared at v39 so the history view's slices (HV1,
-- HV2) add rows and readers and no schema.
CREATE TABLE note_log (
    seq           INTEGER PRIMARY KEY,
    at            TEXT    NOT NULL,
    note          TEXT    NOT NULL,
    kind          TEXT    NOT NULL CHECK (kind IN
                    ('save', 'create', 'rename', 'move', 'delete', 'restore', 'purge', 'rollback')),
    version       BLOB,
    from_parent   TEXT,
    from_sort_key TEXT,
    by            TEXT,
    via           TEXT
) STRICT;

CREATE INDEX note_log_note_idx ON note_log (note, seq);

-- ------------------------------------------- write log (ADR-0070, plan 2320)
--
-- A note write this file refused, kept until a burl that can write the file
-- replays it. One row per refused write, appended by burl-ui or burl-mcp;
-- a replay applies the row and deletes it in one transaction. Outside the
-- hash, never drained or synced, and every copy starts without its rows.
--
-- **Frozen at v42, columns and JSON alike.** An older build appends here to
-- a file whose format is newer than its own, so no later format may change
-- this table or what its JSON means. A change to either, a new `kind`
-- included, is a new log beside this one (`write_log_2`), and no migration
-- drops a log (Paul, REVIEW 2322 Q1). This is log format 1.
--
-- `seq`, `at`, `note`, `kind`, `from_parent`, `from_sort_key` and `by` mean
-- what they mean in `note_log`; for a `create`, `note` is the id the writer
-- minted. `base` is what the writer read, as JSON: a `save`'s lines as
-- `[line stable_id, text]` pairs, a `rename`'s old title, NULL for a `move`.
-- `change` is what it sent, as JSON, typed by `kind`. `writer` is the build
-- that appended the row, as `burl --version` prints it; replay never reads
-- it. Every entry holds its own text, so it replays with nothing else in
-- the file.
CREATE TABLE write_log (
    seq           INTEGER PRIMARY KEY,
    at            TEXT    NOT NULL,
    note          TEXT    NOT NULL,
    kind          TEXT    NOT NULL,
    base          TEXT,
    change        TEXT    NOT NULL,
    from_parent   TEXT,
    from_sort_key TEXT,
    by            TEXT,
    writer        TEXT    NOT NULL
) STRICT;

-- ------------------------------------------------------------- version
--
-- The schema version this file *is*, stamped into the database header so
-- `Burl::Migrate` can tell a file that needs work from one that does not.
-- A database created from this file is already current and is never
-- migrated; a `.burl` written before the version existed reads 0 (the
-- SQLite default) and gets brought forward on the next `Database.open`.
--
-- Bump this and add a step to `Burl::Migrate` in the same commit. The
-- version lives in the header rather than in a table on purpose: it
-- survives every `VACUUM`, costs no row, and is readable from stock
-- `sqlite3` with `PRAGMA user_version;` -- the same recovery-ladder test
-- ADR-0011 applies to everything else in this file.
--
-- **6 to 10, skipping three, and the gap is the point.** 7, 8 and 9
-- have each been stamped into `.burl` files somebody is using: 7 by the
-- shader lineage's step, 8 by this lineage's own `merkle_roots.kind`
-- step before it rebased, 9 by `notes.extension` (#160) on master.
-- Taking a number that is already in the wild would produce two
-- different schemas that `PRAGMA user_version` cannot tell apart, and a
-- file already reading it would *skip* the step in silence.
--
-- 8 is the one worth naming, because it was ours. The retention and
-- merge steps below were written when this branch was the only thing
-- past 6 and 8 was free; master reached 9 first, and the only files
-- ever stamped 8 are this worktree's playgrounds. They come forward
-- like anything else -- the step probes for its column, finds it, and
-- the number moves without the work repeating.
--
-- So the number is bookkeeping and the guard is a probe. No step in
-- `Migrate.run` reads `version` at all any more (ADR-0026, ticket
-- #162); every one of them asks the schema what it is missing, which
-- is what makes them idempotent and order-independent whatever number
-- a file arrives carrying.
--
-- **11** widens `merkle_roots.kind`'s CHECK again, to admit
-- `'checkpoint'` (ADR-0026's proposed fourth kind, ticket #195).
--
-- **12** adds `dictionary` above (ADR-0022, ticket #116). The ticket was
-- written when this number was going to be 6 and says so; five versions
-- landed in between, which is exactly the sort of thing a number nobody
-- guards on stops being able to break.
--
-- **13** is the `shaders` table above (ADR-0023 section 1, ticket #121),
-- arriving from the lineage that stamped 7 -- and it did not reclaim 7
-- on the way in. That paragraph is still true of files in the wild.
--
-- **It was 12 on this branch until 2026-09-02, and master took 12 for
-- `dictionary` while the branch sat.** That is the collision this whole
-- comment describes happening for the third time, to the lineage that
-- caused the first one: the branch renumbered 7 to 12 when it caught up
-- in August, master shipped #116 at 12 in the meantime, and the number
-- had to move again. It cost nothing, and the reason it cost nothing is
-- the rule above -- `Burl::Migrate#to_v13` guards itself by asking
-- whether `shaders` is there rather than by the number, so a file some
-- earlier build of this branch stamped 12 with a `shaders` table in it
-- arrives, is probed for `dictionary`, gains it, and moves to 13. The
-- number changing broke no file precisely because no step reads it.
--
-- **14 is `notes.view`** (ticket #325): which rendering a note opens in.
-- The first number in a while whose allocation was uneventful, and it is
-- worth saying why rather than letting it pass. #325 was filed
-- predicting exactly the collision the paragraphs above describe --
-- master at 12, the shader branch already at 13, so this feature's step
-- would be a second `#to_v13` -- and listed three ways out. The one that
-- happened is the one the shader work recommended independently:
-- ADR-0023 merged to master first, so by the time this step was written
-- there was one lineage again and 14 was simply free. Nothing here
-- solved that; the branch landing did.
--
-- **15 is `write_conflicts`** (ticket #338): the queue a concurrent
-- write leaves behind, which until now was not queued anywhere -- the
-- merge wrote both versions into the body and told nobody. Uneventful
-- for 14's reason, which is now simply the normal state: one lineage,
-- the next number free. Two things about this step are worth knowing
-- when the next one is written. It adds a table *and* an index, so
-- `Burl::Migrate#to_v15` probes for both rather than treating one as
-- proof of the other -- a file that met a build between the two
-- statements is a file with the table and no index. And it writes no
-- rows and moves no hash: `write_conflicts` is local bookkeeping about
-- a merge, not content, so `Merkle.serialize_note` neither sees it nor
-- should, and a migration of a busy file costs two DDL statements.
--
-- **16 is `file_chunks.size_raw`** (ticket #398): what a tier-2 chunk
-- inflates to, so a ranged read can go straight to the chunk holding
-- byte N instead of inflating every chunk in front of it. 15's shape
-- exactly -- a column and an index, one probe each -- and 15's lack of
-- drama.
--
-- **17 is `object_edges` becoming `WITHOUT ROWID`** (ticket #447): a
-- storage clause, not a column or a row, so nothing here reads as a
-- migration at all on a file this schema already built -- which is
-- exactly the shape the paragraph below warns about, caught by running
-- into it rather than by reading the warning first. `just check`
-- caught nine examples this way before this line was bumped to match.
--
-- **18 is `file_settings`, and `'settings'` in `objects.kind`**
-- (ADR-0040, ticket #49). Three things in one step, three probes:
-- the table, the widened CHECK (`#widen_object_kinds`' rebuild again,
-- with the list parameterised so `#to_v5`'s emitted DDL is byte for
-- byte what it was), and the live root dropped -- because the root tag
-- moves to `burl-tree-v2` and `#live_tree_current?` reads a *note's*
-- tag, never the root's, so without the drop every existing file would
-- keep a v1 root under a binary reading v2 (ADR-0016's 2026-09-08
-- amendment corrects the addendum that said otherwise). Every file
-- rehashes once on the open that lands it.
--
-- **Forgetting this line is what a bump actually costs**, and it is
-- worth writing down where the next person will bump it. A build whose
-- `Migrate::CURRENT_VERSION` is ahead of this stamp creates a file with
-- the *current* schema under the *previous* number, so every probe
-- passes, `Migrate.run` reports it wrote nothing -- and the forward-only
-- stamp at the end of the run still fires. That is a write to the
-- SQLite image with no lean-tail rebuild behind it (ADR-0011), so the
-- file grows and its ZIP end-of-central-directory stops being where the
-- tail says. Eight examples failed that way here, in five different
-- spec files, and only three of them were about a version number.
--
-- **21 is #542**: every hash column becomes a 32-byte BLOB and a note
-- object stops carrying its blocks' and children's hashes inline
-- (`burl-note-v5`, `burl-tree-v3`). `Migrate.to_v21` clears the object
-- store and the rebuild at the end of `Migrate.run` refills it from
-- `notes`/`blocks`, so every checkpoint, retention snapshot and fork
-- pin in every existing file is gone the once.
--
-- The paragraph above earned itself again: this bump forgot this line
-- and **eleven examples across seven spec files** went red, three of
-- them about a version number and the other eight about file sizes,
-- schema stamps and a WAL mode.
--
-- **22 is #538**: `notes.archived`, the flag that decides whether a
-- note may be written to. Three things rather than one, and only the
-- first is a column: `Migrate.to_v22` is an `ALTER TABLE ADD COLUMN`
-- on a file that predates it, `to_v22_trigger` puts the column into
-- `notes_set_updated_at`'s `UPDATE OF` list with a probe of its own,
-- and the serialisation moves to `burl-note-v6` -- which carries no
-- number, because a tag lives in the hashed bytes and the rehash at
-- the end of `Migrate.run` fires off the tag rather than off this.
--
-- And the paragraph above earned itself a third time, from the other
-- direction: this line was found by the eleven-red run it predicts,
-- inside the same commit that added the column.
--
-- **23 is #525's guidance**: `guidance_blocks`, a second block set hung
-- off a note by `note_id`, and the serialisation moves to
-- `burl-note-v7` -- a marker byte in the note's body saying whether it
-- carries guidance, and the guidance object's hash first in its edges.
-- `Migrate.to_v23` creates one table and touches no existing row; the
-- rehash at the end of `Migrate.run` fires off the tag rather than off
-- this number, exactly as 22 did.
--
-- **25 is #525's guidance acceptance and cascade stop**: two tables,
-- `guidance_acceptance` and `guidance_stops`, neither in the merkle
-- hash and neither altering `notes` -- so `Migrate.to_v25` creates them
-- and nothing rehashes. The paragraph above earned itself again: this
-- bump forgot this line and **nine examples across five spec files**
-- went red, none of them about guidance.
--
-- **26 is ADR-0024's binding table** (slice 7 of #250's plan): one
-- table and one trigger, in the merkle hash nowhere and altering no
-- existing table -- so `Migrate.to_v26` creates them and nothing
-- rehashes, which is 25's shape exactly. The number was taken on the
-- day the step was written and the step is guarded by
-- `table?(conn, "bindings")` and by nothing else (ADR-0025, ticket
-- #162): ADR-0024's own 2026-09-02 amendment names a number that was
-- already stale when it was written, and that amendment is what this
-- line is obeying rather than repeating.
--
-- The paragraph above did not have to earn itself a fifth time: this
-- line and `Migrate::CURRENT_VERSION` moved in the same edit as the
-- table, before anything was run.
--
-- **27 is ADR-0052's annotations**: one table, two indexes, three
-- triggers on `blocks`, and `'annotations'`/`'annotation'` in
-- `objects.kind` (`#widen_object_kinds`' rebuild). **No rehash**, which is
-- new for a step that adds a hashed kind: an unannotated note still
-- serialises as `burl-note-v7`, and a file migrated to 27 has no
-- annotated note yet.
--
-- **28 is ADR-0052's 2026-10-07 amendment, removing a remark**: three
-- columns on `annotations` -- `removed`, a per-annotation `removed_seq`
-- and `removed_at` -- added by `ALTER TABLE ADD COLUMN` (`#to_v22`'s
-- shape, rewriting no row). **No rehash**: a remark never acted on still
-- serialises as `burl-annotation-v1`, and every row migrates in at
-- `removed_seq` 0. This line and `Migrate::CURRENT_VERSION` moved in the
-- same edit as the columns.
--
-- **29 is ADR-0053's `note_seen`** (plan 409 slice 4): two tables,
-- `note_seen` and `note_seen_baseline`, in the merkle hash nowhere and
-- altering no existing table, so `Migrate.to_v29` creates them and
-- nothing rehashes -- 25's shape. This line and
-- `Migrate::CURRENT_VERSION` moved in the same edit as the table.
--
-- **30 is `imports.copy_id` without its foreign key** (BUG FORGETFK,
-- plan 280): `Migrate.to_v30` rebuilds `imports`, keeping every row and
-- `merge_conflicts`' key to it. Not hashed, so nothing rehashes. A
-- build at 29 opens a v30 file and leaves it at 30 (measured with
-- v1.68.0). This line and `Migrate::CURRENT_VERSION` moved in the same
-- edit as the table.
--
-- **31 is ADR-0054's held proposal and TABLE-RESOLVE's cell**, one step
-- because Paul batched them (plan 1009 slice 10, plan 280 MR-SCHEMA):
-- `imports.state` and `.superseded_by` by `ALTER`, `merge_conflicts`
-- rebuilt with `cell`, `kind`, `decided_by` and `undo_root` and its key
-- moved to `merge_conflicts_one_per_cell`, and the new `senders`. Nothing
-- hashed, so nothing rehashes. The one write into an existing row is a
-- drain's `state`: `open` while a row it queued is unanswered, otherwise
-- `accepted` (Paul, REVIEW 1070 Q2). This line and `Migrate::CURRENT_VERSION` moved in the
-- same edit as the tables.
--
-- **32 is plan 411's identity tables** (SLICE ID1-SCHEMA, note 1103):
-- `attribution_writes`, `line_attributions`, `identity_keys`,
-- `alias_certificates`, `cross_signatures` and `root_signatures`, new and
-- empty. Nothing hashed and no existing table altered, so nothing
-- rehashes: 29's shape. This line and `Migrate::CURRENT_VERSION` moved in
-- the same edit as the tables.
--
-- **33 is ADR-0055, a drain that carries attachments** (plan 280, #588):
-- `shortcuts.origin`, `imports.carried_attachments` and
-- `imports.skipped_attachments` by `ALTER`, and
-- `merge_conflicts` rebuilt so `kind` admits `attachment`, with the
-- `attachment` column. Attachments were already hashed, so nothing
-- rehashes. This line and `Migrate::CURRENT_VERSION` moved in the same
-- edit as the tables.
--
-- **34 is the recipe format and recipe acceptance** (plan 430, slices 2
-- and 3): `notes` rebuilt so `format` admits `recipe`, every row copied
-- unchanged, and `recipe_acceptance` created, a new table outside the
-- hash. Nothing hashed moves, so nothing rehashes. This line and
-- `Migrate::CURRENT_VERSION` moved in the same edit as the tables.
--
-- **35 is a recipe's accepted reach** (plan 430, slice 4a):
-- `recipe_acceptance` gains `reach`, by `ALTER` on an upgraded file.
-- Outside the hash, so nothing rehashes. This line and
-- `Migrate::CURRENT_VERSION` moved in the same edit as the column.
--
-- **36 is three costs of every edit and save** (plan 1509): the FTS
-- update trigger names the columns it reads, and `notes` gains
-- `notes_updated_at_idx` and `notes_archived_idx`. Nothing hashed moves,
-- so nothing rehashes. This line and `Migrate::CURRENT_VERSION` moved in
-- the same edit as the trigger and the indexes.
--
-- **37 is a notebook's id and a served fork's holder** (plan 1629,
-- ADR-0059): `notebook_identity`, one row outside the hash, and
-- `published_copies.holder`. Nothing hashed moves, so nothing rehashes. This
-- line and `Migrate::CURRENT_VERSION` moved in the same edit as the table and
-- the column.
--
-- **38 is a key revocation** (plan 411, SLICE F4b): `key_revocations`, new
-- and empty, outside the hash. Nothing hashed moves, so nothing rehashes.
-- This line and `Migrate::CURRENT_VERSION` moved in the same edit as the
-- table.
--
-- **38 also carries a recipe run** (plan 430, slice 6, ADR-0061):
-- `recipe_runs`, new and empty, outside the hash. Paul ruled that v38 carries
-- both tables and ships once.
--
-- **38 also carries a stamp** (plan 1857, ADR-0062): `stamps` and
-- `stamp_removals`, new and empty, outside the hash, with one index on
-- `stamps` (a note's stamps) and one on `sqlar` (a sticker's picture by
-- hash). Nothing hashed moves, so nothing rehashes. Paul ruled the table rides
-- v38, and design F (a spot on the page, not a line) was settled before the
-- tag, so the table is this one.
--
-- **38 also carries the sync record** (plan 247, slice B): `sync_peers` and
-- `sync_peer_roots`, new and empty, outside the hash and local to the file.
-- Paul ruled they ride v38 because no release carries it yet. Nothing hashed
-- moves, so nothing rehashes.
--
-- **38 also carries delta edges** (plan 247, slice C, ADR-0063):
-- `edge_copies`, new and empty. Every row a file already holds is a full
-- list, so nothing is rewritten and nothing rehashes. A file with a
-- `seq = -1` row in `object_edges` and no `edge_copies` has lost the table,
-- and opening it refuses (`Migrate#to_v38`).
--
-- **39 also carries the note log** (plan 285 DELETEGUARD F2, ADR-0067):
-- `note_log` and its index, new and empty, outside the hash and local to
-- this machine. The coordinator ruled it rides v39 because no release
-- carries v39 yet. Nothing hashed moves, so nothing rehashes.
--
-- **40 is trust, and a durable arrival order** (plan 411, REVIEW 2187):
-- `trust_records` and `guidance_writes`, new and empty, and
-- `line_attributions` rebuilt with `arrival INTEGER PRIMARY KEY`, filled
-- from each row's rowid. All outside the hash, so nothing rehashes. Paul
-- ruled the three ship together, after v39. This line and
-- `Migrate::CURRENT_VERSION` moved in the same edit as the tables.
--
-- **41 is shader signatures** (plan 411, REVIEW 2247, SHADER-TRUST):
-- `shader_writes`, new and empty, outside the hash. Its own number because
-- v40 had already run on notebooks; a step that has run is frozen.
--
-- **42 is the write log** (plan 2320, ADR-0070, WLOG-1): `write_log`, new
-- and empty, and `note_log.via`. Both outside the hash, so nothing
-- rehashes. A table and a column older builds do not declare, so every burl
-- at 41 or older opens a v42 file read-only (ADR-0025).
--
-- **43 is the proposal pane** (plan 280, MR-PANE, note 1068):
-- `imports.source_name`, `applied_notes` and `applied_blocks`, and
-- `merge_conflicts.resolution = 'superseded'`.
--
-- **44 is the per-note attachment filename** (plan 280, #418-b):
-- `note_files.filename`, rebuilt NOT NULL and filled from `files.name_hint`,
-- the name every note object already hashed, so nothing rehashes.
--
-- **45 is a counter on a guidance write** (plan 2542):
-- `guidance_writes.counter` and `guidance_acceptance.at_counter`.
--
-- **46 is a signature on every accept** (plan 2542):
-- `guidance_acceptance.signature` and `recipe_acceptance.signature`,
-- NULL on every row that was there. Outside the hash, so nothing rehashes.
PRAGMA user_version = 46;

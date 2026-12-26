require "./spec_helper"

# The schema as it shipped before this migration existed, read at compile
# time so the spec binary carries it the same way `Database::SCHEMA_SQL`
# carries the current one — a spec that read it off disk at runtime would
# pass or fail depending on where it was run from.
SCHEMA_V0_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v0.sql") }}

# `notes` as it stood before ticket #160, for the examples about a file
# another lineage has already stamped. Read the same way and for the same
# reason as `SCHEMA_V0_SQL` above.
NOTES_PRE_160_SQL = {{ read_file("#{__DIR__}/fixtures/notes_pre_extension.sql") }}

# A `user_version` past everything this build knows how to stamp: the
# header integer some *other* lineage allocated, on a file whose schema
# is nevertheless missing something. Every "stamped past N" example below
# is about that disagreement, and every one of them also asserts that the
# migration leaves the number alone -- forward only, which is the whole
# of what the stamp still does.
#
# **Derived rather than written down, because writing it down has gone
# stale on every single bump** (ticket #325). It was `10` when #160
# introduced this family, `14` when ADR-0023 arrived, and `13` and `15`
# in different examples by the time master reached `CURRENT_VERSION = 13`
# -- and the moment #325 took 14 the five examples pinned at 13 failed,
# for the right reason and to nobody's benefit: a file at 13 had simply
# become an old file, carried forward like any other, so the fixtures had
# stopped being foreign-lineage files at all and the assertions were
# testing the opposite of what they say.
#
# That is the same failure this whole file is about -- a number written
# in one place going quietly wrong somewhere else -- committed by the
# spec that exists to catch it. `+ 1` cannot: it is above whatever
# `Migrate.run` will stamp, by construction, at every version there will
# ever be.
FOREIGN_VERSION = Burl::Migrate::CURRENT_VERSION + 1

# And the schema as it shipped at version 6 — the last release before
# `shaders`, read the same way and for the same reason.
#
# A second fixture rather than more examples over the first one, because
# the two files ask different questions. `schema_v0.sql` proves the whole
# ladder still runs; this one is the file actually on somebody's disk when
# they upgrade, and it is the only fixture that reaches `to_v13` with
# `user_version` genuinely reading 6 rather than 0.
#
# It is still called v6 rather than being rewritten to v11, and that is
# deliberate: it is a *historical artifact*, the schema a real release
# shipped, and the thing it proves is that such a file migrates. A
# fixture edited to keep pace with `CURRENT_VERSION` would be a fixture
# nobody ever had.
SCHEMA_V6_SQL = {{ read_file("#{__DIR__}/fixtures/schema_v6.sql") }}

# A `.burl` on the old schema with something of every kind in it: notes in
# a tree, both directions of `links`, a small `sqlar` attachment, a large
# chunked one across `files`/`file_chunks`/`note_files`, and a `shortcut`.
#
# Four of those five tables reference `notes(id)` with `ON DELETE CASCADE`,
# which is precisely why the fixture has to contain them: the migration
# drops and recreates `notes`, and the single most likely way to get this
# wrong is to do that with foreign keys enabled and cascade the user's
# entire attachment set into nothing. A fixture with only notes in it
# would pass a broken migration.
private def with_v0_db(&)
  path = File.tempname("burl-spec-v0", ".burl")
  replay_sql_script(SCHEMA_V0_SQL, into: path)

  db = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?foreign_keys=1")
  begin
    # Sibling order is deliberately *not* id order: `Welcome` (id 1) sorts
    # after `Preface` (id 5) at the root, and `Later` (id 3) after `Sooner`
    # (id 4) under it. A migration that assigned new keys by rowid would
    # look perfectly fine on a fixture whose two orders agreed.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 2.0, 'Welcome', 'Start here, see [[Sooner]].')"
    # `Preface`'s link resolves to nothing, and that is its job in this
    # fixture: the v2 pass binds an id into every link it can resolve
    # and must leave this one exactly as typed, because inventing an id
    # for a dangling link would be inventing a target.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (5, NULL, 1.0, 'Preface', 'Read me first, then [[No such note]].')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (3, 1, 2.0, 'Later', 'A note about pelicans.')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (4, 1, 1.0, 'Sooner', 'A note about herons.', 'plain')"
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, rich_spans) VALUES (2, 4, 1.0, 'Styled', 'Bold words here.', 'richtext', '[{\"from\":0,\"to\":4,\"bold\":true}]')"

    # The note the v5 step can silently damage, and the reason it is in
    # the shared fixture rather than in one example: `blocks` splits every
    # body in the file, so a body with a trailing newline, a run of blank
    # lines and a line that is only whitespace is what says whether the
    # split is lossless. A fixture of one-line bodies would pass a
    # migration that dropped every empty line in the database.
    db.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES " \
            "(6, NULL, 3.0, 'Awkward', 'First line\n\n\nFourth line\n   \n')"

    db.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (1, 4, 'ref')"
    db.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (3, 1, 'tag')"

    db.exec "INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data) " \
            "VALUES ('notes/3/plan.txt', 3, 'plan.txt', 'text/plain', 5, X'68656c6c6f')"

    db.exec "INSERT INTO files (id, content_hash, name_hint, mime, size_raw, size_stored, codec) " \
            "VALUES (7, 'abc123', 'big.bin', 'application/octet-stream', 6, 6, 'stored')"
    db.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (7, 0, X'010203')"
    db.exec "INSERT INTO file_chunks (file_id, seq, data) VALUES (7, 1, X'040506')"
    db.exec "INSERT INTO note_files (note_id, file_id) VALUES (4, 7)"

    db.exec "INSERT INTO shortcuts (id, note_id, filename, external_path) " \
            "VALUES (1, 2, 'talk.pdf', '/home/you/Documents/talk.pdf')"
  ensure
    db.close
  end

  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

# A `.burl` from before shaders: everything a *used* file has -- blocks
# for every note, a complete Merkle tree, an FTS index, a note wearing an
# icon -- and no `shaders` table, stamped 6.
#
# **The technique changed when this branch merged, and the reason is
# worth stating because the obvious version no longer compiles.** What
# stood here replayed `schema_v6.sql` and then seeded it through
# `Burl::Notes`, on the argument that a fixture of bare `INSERT`s has
# nothing for a migration to disturb. That argument still holds; the
# implementation cannot. `Notes#create` names `notes.extension` in its
# INSERT since #160, and a v6 `notes` has no such column -- which is
# `#to_v3`'s rule arriving one level up: **a migration step is a
# historical artifact and `Notes` is not.** There is one `Notes` in the
# binary and it speaks the current schema.
#
# So the file is built the way `with_foreign_lineage_db` and
# `with_pre_checkpoint_db` build theirs: migrate the 0.x fixture all the
# way forward with the shipping code, so every derived thing is real and
# was made by the code that makes it, then wind back exactly the one
# thing v13 is about. Everything except `shaders` stays what the current
# migration produces, so an example that fails afterwards has failed
# about `shaders` and nothing else.
#
# `SCHEMA_V6_SQL` is therefore no longer read by this helper. It stays as
# a fixture on `migrate_spec.cr`'s own terms -- see the constant.
#
# The `VACUUM` is not tidiness. ADR-0011's lean tail is bytes appended
# past the SQLite database, and `#to_v13` has to rebuild it; the example
# that asserts so needs the file to genuinely *not* have one first, and
# "the DROP probably shrank the file past it" is not a fixture. A VACUUM
# rewrites the database from scratch, which is also exactly what a plain
# `sqlite3` session would leave behind.
private def with_v6_db(&)
  with_v0_db do |path|
    db = Burl::Database.open(path)
    begin
      notes = Burl::Notes.new(db.db)
      # One note deliberately wears an icon naming a shader the file has
      # no table to hold, which is what the version *before* shaders
      # looks like and is the case a `notes.icon REFERENCES
      # shaders(name)` would have made impossible to migrate into.
      wearer = notes.all.find { |n| n.title == "Later" }.not_nil!
      notes.set_icon(wearer.id, "diamond")
      db.save
    ensure
      db.close
    end

    with_raw_db(path) do |raw|
      raw.exec "DROP TABLE shaders"
      raw.exec "VACUUM"
      raw.exec "PRAGMA user_version = 6"
    end

    yield path
  end
end

# Comments and quoting differ between a table SQLite stored from
# schema.sql and one it stored from the migration's own DDL (the rename in
# step 7 leaves the name quoted), and neither difference means anything.
# Everything else does.
#
# **Punctuation spacing is the third such difference** (ticket #325).
# `ALTER TABLE ... ADD COLUMN` does not re-derive the stored DDL text: it
# splices the new column in immediately after the last column definition
# of what was already there, so `#to_v14` leaves `extension TEXT\n, view
# TEXT) STRICT` where schema.sql wrote `extension TEXT,\n    view TEXT\n)
# STRICT`. Collapsing the runs of whitespace, as the line below already
# did, brings those to `TEXT , view TEXT) STRICT` and `TEXT, view TEXT )
# STRICT` -- still different, and different about nothing. Dropping the
# space *before* a `,` or a `)` is the same claim the two above make and
# is exactly as narrow: it cannot hide a column, a type, a default or a
# constraint, only where SQLite happened to put a newline.
#
# **"After the last column" and "before the closing paren" are the same
# place only for a table with no table-level constraint** -- which is
# what `notes` is, so #325 read the general rule off the one case that
# cannot distinguish them, and this comment said "before the closing
# paren" until #525 met a table that could. Measured on sqlite 3.53.3
# against `merge_conflicts`, which carries
# `UNIQUE (import_id, block_stable_id)`: the added column lands between
# `created_at` and that UNIQUE, not after it. Which matters here and not
# only pedantically -- `normalize_sql` does not reorder, so a schema.sql
# author matching a migrated file has to write the column where SQLite
# will splice it -- and writing it after the constraint is not merely
# unequal, it is a `CREATE TABLE` SQLite refuses: measured,
# `near "c": syntax error`, because a column definition may not follow
# a table constraint. Which is presumably WHY the splice goes where it
# does: the stored text has to stay something SQLite can parse on the
# next open.
private def normalize_sql(sql : String?) : String?
  return nil unless sql
  sql.lines.map { |line| line.sub(/--.*$/, "") }.join(" ")
    .gsub(/\s+/, " ").gsub('"', "").gsub(/ ([,)])/, "\\1").strip
end

private def schema_of(db : DB::Database) : Array({String, String, String?})
  rows = [] of {String, String, String?}
  db.query("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name") do |rs|
    rs.each { rows << {rs.read(String), rs.read(String), normalize_sql(rs.read(String?))} }
  end
  rows
end

private def scalar_i(db : DB::Database, sql : String) : Int64
  db.scalar(sql).as(Int64)
end

# The rowid behind a stable id -- what a note object names is the portable
# half of the identity, and a spec comparing it against a row has to come
# back the other way.
private def top_id(notes : Burl::Notes, stable_id : String) : Int64
  notes.resolve_stable_id(stable_id).not_nil!
end

# The `notes` DDL as SQLite stored it, normalised the way `schema_of`
# normalises everything else. One object rather than the whole schema,
# because the #160 examples are about this table and a whole-schema diff
# would report the same fact less legibly.
private def notes_ddl(path : String) : String
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    normalize_sql(raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'notes'").as(String)).not_nil!
  ensure
    raw.close
  end
end

# `merkle_roots`'s DDL, for the ticket #195 examples below -- the same
# reason `notes_ddl` exists for #160's.
private def merkle_roots_ddl(path : String) : String
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    normalize_sql(raw.scalar("SELECT sql FROM sqlite_schema WHERE name = 'merkle_roots'").as(String)).not_nil!
  ensure
    raw.close
  end
end

private def user_version(path : String) : Int64
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    raw.scalar("PRAGMA user_version").as(Int64)
  ensure
    raw.close
  end
end

# A current `.burl` wound back to master's `notes` -- four formats, no
# `extension` -- and stamped with a `user_version` some other lineage
# allocated.
#
# This is the file the whole schema analysis behind #160 is about, and
# building it by *downgrading* a migrated database rather than by
# hand-writing a whole second fixture is deliberate: everything except
# `notes` stays exactly what the current migration produces, so an
# example that fails afterwards has failed about `notes` and nothing
# else.
private def with_foreign_lineage_db(version : Int32, &)
  with_v0_db do |path|
    # Forward first, so the file is complete and current in every other
    # respect -- blocks, the Merkle tree, the FTS index, the ZIP tail.
    Burl::Database.open(path).close

    replay_sql_script(NOTES_PRE_160_SQL, into: path)
    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    begin
      raw.exec "PRAGMA user_version = #{version}"
    ensure
      raw.close
    end

    yield path
  end
end

# A current `.burl` with `merkle_roots.kind`'s CHECK wound back to the
# shape before `'checkpoint'` was added, and `version` stamped over the
# top -- `with_foreign_lineage_db`'s technique, applied to the table
# #195's step widens rather than to `notes`. Built by rebuilding the
# table down from a fully-migrated file (blocks, the Merkle tree, the
# FTS index, `kind`/`reason` themselves all already current) instead of
# hand-writing a second fixture, so an example that fails afterwards has
# failed about the CHECK and nothing else.
private def with_pre_checkpoint_db(version : Int32, &)
  with_v0_db do |path|
    Burl::Database.open(path).close

    with_raw_db(path) do |raw|
      raw.exec <<-SQL
        CREATE TABLE merkle_roots_old (
            name       TEXT PRIMARY KEY,
            hash       BLOB NOT NULL REFERENCES objects(hash),
            kind       TEXT NOT NULL DEFAULT 'pin' CHECK (kind IN ('live', 'pin', 'history')),
            reason     TEXT,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      raw.exec "INSERT INTO merkle_roots_old SELECT name, hash, kind, reason, created_at FROM merkle_roots"
      raw.exec "DROP INDEX merkle_roots_one_live"
      raw.exec "DROP TABLE merkle_roots"
      raw.exec "ALTER TABLE merkle_roots_old RENAME TO merkle_roots"
      raw.exec "CREATE UNIQUE INDEX merkle_roots_one_live ON merkle_roots (kind) WHERE kind = 'live'"
      raw.exec "PRAGMA user_version = #{version}"
    end

    yield path
  end
end

# --------------------------------------------------------------------
# The `burl-note-v3` rehash (ticket #169)
# --------------------------------------------------------------------
#
# There is no way to *find* a file carrying a `burl-note-v2` tree except
# by writing one, because the only thing that ever wrote one is a burl
# that no longer exists. So the two writers below are the v2
# serialisation, kept here and nowhere else, and the helper after them
# winds a current file's object store back to it -- the same move
# `with_foreign_lineage_db` makes for `notes`, and for the same reason:
# everything except the tree stays exactly what the current migration
# produces, so an example that fails afterwards has failed about the
# tree.

private def net_v2(io : IO, value : String) : Nil
  io << value.bytesize << ':' << value << ','
end

private def opt_v2(io : IO, value : String?) : Nil
  if value
    io << '+'
    net_v2(io, value)
  else
    io << '-'
  end
end

# `Merkle.serialize_note` exactly as it stood at `burl-note-v2`: the same
# fields in the same order, and no `extension` -- which is the whole
# ticket, stated as the bytes it was.
private def serialize_note_v2(stable_id : String, parent_stable_id : String?,
                              sort_key : String, title : String, format : String,
                              icon : String?, rich_spans : String?,
                              blocks : Array(String), children : Array(String)) : String
  String.build do |io|
    net_v2(io, "burl-note-v2")
    net_v2(io, stable_id)
    opt_v2(io, parent_stable_id)
    net_v2(io, sort_key)
    net_v2(io, title)
    net_v2(io, format)
    opt_v2(io, icon)
    opt_v2(io, rich_spans)
    net_v2(io, blocks.size.to_s)
    blocks.each { |block| net_v2(io, block) }
    net_v2(io, children.size.to_s)
    children.each { |child| net_v2(io, child) }
  end
end

private record V2Row,
  id : Int64,
  parent_id : Int64?,
  stable_id : String,
  sort_key : String,
  title : String,
  format : String,
  extension : String?,
  icon : String?,
  rich_spans : String?,
  # Not a field the v2 serialisation ever saw -- `#serialize_note_v2`
  # below does not take it. It is here because the *other* arm of this
  # helper calls the real current serialiser, which since
  # `burl-note-v6` does, and reading it off the row is what keeps that
  # arm genuinely current rather than a constant this fixture asserts
  # into existence.
  archived : Bool

# Replaces `db`'s whole object store with the tree the same rows hash to
# under `burl-note-v2`. Block and root objects are untouched by the bump,
# so `Merkle`'s own writers are used for those -- only the note object
# moved, and only the note object is reimplemented.
private def wind_tree_back_to_v2(db : DB::Database, stale : Set(String)? = nil) : String
  rows = [] of V2Row
  db.query(<<-SQL) do |rs|
    SELECT id, parent_id, stable_id, sort_key, title, format, extension, icon, rich_spans, archived
      FROM notes ORDER BY sort_key
    SQL
    rs.each do
      rows << V2Row.new(
        id: rs.read(Int64), parent_id: rs.read(Int64?), stable_id: rs.read(String),
        sort_key: rs.read(String), title: rs.read(String), format: rs.read(String),
        extension: rs.read(String?),
        icon: rs.read(String?), rich_spans: rs.read(String?),
        archived: rs.read(Int64) != 0)
    end
  end

  blocks = Hash(Int64, Array({String, String, String?})).new { |h, k| h[k] = [] of {String, String, String?} }
  db.query("SELECT note_id, stable_id, text, rich_spans FROM blocks ORDER BY note_id, ordinal") do |rs|
    rs.each { blocks[rs.read(Int64)] << {rs.read(String), rs.read(String), rs.read(String?)} }
  end

  by_parent = Hash(Int64?, Array(V2Row)).new { |h, k| h[k] = [] of V2Row }
  stable_ids = {} of Int64 => String
  rows.each do |row|
    by_parent[row.parent_id] << row
    stable_ids[row.id] = row.stable_id
  end

  # {hash, kind, body, children}, child before parent.
  objects = [] of {String, String, String, Array(String)}
  note_hashes = {} of Int64 => String

  hash_children = uninitialized Proc(Int64?, Array(String))
  hash_children = ->(parent_id : Int64?) do
    (by_parent[parent_id]? || [] of V2Row).map do |row|
      kids = hash_children.call(row.id)
      block_hashes = (blocks[row.id]? || [] of {String, String, String?}).map do |block|
        text = Burl::Merkle.serialize_block(block[0], block[1], block[2])
        hash = Burl::Merkle.digest(text)
        objects << {hash, "block", text, [] of String}
        hash
      end
      parent_sid = row.parent_id.try { |pid| stable_ids[pid]? }
      # The two halves hash differently now (#542) and that is the
      # fixture being honest rather than a special case: a v2 object is
      # self-contained, so its hash is the digest of its own bytes; a v5
      # object names its blocks and children as edges, so its hash is
      # over the preimage and only `Blob.of` composes it.
      text, hash =
        if stale.nil? || stale.includes?(row.stable_id)
          v2 = serialize_note_v2(row.stable_id, parent_sid,
            row.sort_key, row.title, row.format, row.icon, row.rich_spans, block_hashes, kids)
          {v2, Burl::Merkle.digest(v2)}
        else
          # The real current serialiser, not a copy: a hand-written v5
          # here would rot the day the tag moves, and the whole point of
          # a mixed tree is that the current half is genuinely current.
          blob = Burl::Merkle::Blob.of("note",
            Burl::Merkle.serialize_note(
              Burl::Merkle::Row.new(id: row.id, parent_id: row.parent_id,
                stable_id: row.stable_id, sort_key: row.sort_key, title: row.title,
                format: row.format, extension: row.extension, icon: row.icon,
                rich_spans: row.rich_spans, archived: row.archived),
              parent_sid, block_hashes.size, kids.size),
            block_hashes + kids)
          {blob.text, blob.hash}
        end
      objects << {hash, "note", text, block_hashes + kids}
      note_hashes[row.id] = hash
      hash
    end
  end

  top = hash_children.call(nil)
  root = Burl::Merkle::Blob.of("root", Burl::Merkle.serialize_root(top.size, false), top)
  root_hash = root.hash
  objects << {root_hash, "root", root.text, top}

  db.exec "DELETE FROM merkle_roots"
  db.exec "DELETE FROM note_hashes"
  db.exec "DELETE FROM object_edges"
  # ADR-0056: this fixture's v0 file holds large files, so opening it
  # writes `burl-note-v9` objects, which the delete guard keeps. This is
  # test surgery, so it lifts the guard for its one delete, as
  # `Merkle#gc!` does.
  db.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
  db.exec "DELETE FROM objects"
  db.exec "DELETE FROM object_delete_allowed"
  objects.each do |(hash, kind, body, children)|
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, ?, ?, ?)",
      hash_bin(hash), kind, body.bytesize.to_i64, body
    children.each_with_index do |child, seq|
      db.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
        hash_bin(hash), seq.to_i64, hash_bin(child)
    end
  end
  note_hashes.each do |note_id, hash|
    db.exec "INSERT INTO note_hashes (note_id, hash) VALUES (?, ?)", note_id, hash_bin(hash)
  end
  db.exec "INSERT INTO merkle_roots (name, hash) VALUES (?, ?)", Burl::Merkle::LIVE_ROOT, hash_bin(root_hash)
  root_hash
end

# A current `.burl` whose tree is `burl-note-v2` and whose one code note
# already carries an extension the old serialisation could not see.
#
# The extension is set through raw SQL *before* the wind-back, so the v2
# tree is the tree that file genuinely had: an older burl would have
# written exactly these hashes, because `extension` was outside them.
# That is the bug, on disk, ready for the migration to find.
private def with_pre_v3_tree_db(&)
  with_v0_db do |path|
    Burl::Database.open(path).close

    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    v2_root = ""
    begin
      raw.exec "UPDATE notes SET format = 'code', extension = 'cr' WHERE id = 4"
      v2_root = wind_tree_back_to_v2(raw)
    ensure
      raw.close
    end

    yield({path, v2_root})
  end
end

# A file whose live tree is **mixed**: the note the old guard sampled is
# current, and every other note is `burl-note-v2` (#439).
#
# This is #387's shape as a fixture. The old probe read the live root's
# first top-level child by `seq` and concluded from it, so a tree whose
# first child is current reported current however stale the rest was --
# and on this fixture "the rest" is four notes of five, including one
# nested two deep that no query rooted at the live root's direct
# children reaches at all.
#
# The kept note is chosen by the *same query the old guard used*, rather
# than by name, so this cannot drift into testing a different note than
# the one that was sampled.
private def with_mixed_v2_tree_db(&)
  with_v0_db do |path|
    Burl::Database.open(path).close

    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    mixed_root = ""
    kept = ""
    begin
      kept = raw.scalar(<<-SQL, Burl::Merkle::LIVE_ROOT).as(String)
        SELECT n.stable_id
          FROM merkle_roots r
          JOIN object_edges e ON e.parent_hash = r.hash
          JOIN objects o ON o.hash = e.child_hash AND o.kind = 'note'
          JOIN note_hashes nh ON nh.hash = o.hash
          JOIN notes n ON n.id = nh.note_id
         WHERE r.name = :name
         ORDER BY e.seq
         LIMIT 1
        SQL
      stale = Set(String).new
      raw.query("SELECT stable_id FROM notes") do |rs|
        rs.each { sid = rs.read(String); stale << sid unless sid == kept }
      end
      mixed_root = wind_tree_back_to_v2(raw, stale)
    ensure
      raw.close
    end

    yield({path, mixed_root, kept})
  end
end

# A file whose live tree is current at **every top level** and stale at
# one nested note (#439).
#
# This is the fixture that separates the fix from the narrowing that
# looks like it. #439 offers "one `EXISTS` over the live root's note
# children", and on this repo's own `burl.burl` the live root's direct
# note children are 13 of 80 notes -- a nested note is a child of its
# parent *note*, not of the root, so no query rooted at the root's
# direct children reaches it at any width. Only a recursive walk does.
#
# `Styled` sits two levels down (root -> Welcome -> Sooner -> Styled),
# so every top-level object here is genuinely current and the only
# counterexample is out of reach of the non-recursive answer.
private def with_nested_v2_tree_db(&)
  with_v0_db do |path|
    Burl::Database.open(path).close

    raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
    mixed_root = ""
    deep = ""
    begin
      # The deepest note, found by walking `notes` rather than by name,
      # so the fixture says "nested" rather than "called Styled".
      deep = raw.scalar(<<-SQL).as(String)
        WITH RECURSIVE depth(id, d) AS (
            SELECT id, 0 FROM notes WHERE parent_id IS NULL
            UNION ALL
            SELECT n.id, depth.d + 1 FROM notes n JOIN depth ON n.parent_id = depth.id
        )
        SELECT n.stable_id FROM depth JOIN notes n ON n.id = depth.id
         ORDER BY depth.d DESC, n.id LIMIT 1
        SQL
      mixed_root = wind_tree_back_to_v2(raw, Set{deep})
    ensure
      raw.close
    end

    yield({path, mixed_root, deep})
  end
end

# The tag every note object the live root reaches begins with, as a set --
# one element on a coherent file, and the thing the migration's guard
# reads off one object.

# The tag every note object a current build writes begins with, derived
# rather than spelled -- so a tag bump moves these examples with it
# instead of leaving them asserting a constant that used to be true.
# #60 bumped v3 to v4 and every literal below had to be found by
# failure; this is what stops the next one costing that.
private def current_note_tag : String
  Burl::Merkle.tag_prefix("note").not_nil!
end

# The note tags a fully current live tree holds (ADR-0056): `-v7` for a
# note with no large file, `-v9` for one with, and no other. The v0 fixture
# these examples open holds large files, so both appear.
private def current_live_tags(db : DB::Database) : Set(String)
  tags = Set{current_note_tag}
  if db.scalar("SELECT count(*) FROM note_files").as(Int64) > 0
    tags << Burl::Merkle.tag_prefixes("note")[2]
  end
  tags
end

private def live_note_tags(db : DB::Database) : Set(String)
  tags = Set(String).new
  db.query(<<-SQL, Burl::Merkle::LIVE_ROOT) do |rs|
    WITH RECURSIVE reachable(hash) AS (
        SELECT hash FROM merkle_roots WHERE name = :name
        UNION
        SELECT e.child_hash FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash
    )
    SELECT o.body FROM reachable r JOIN objects o ON o.hash = r.hash WHERE o.kind = 'note'
    SQL
    rs.each { tags << rs.read(String)[0, 16] }
  end
  tags
end

# --------------------------------------------------------------------
# Ticket #162: the fixtures for a schema and a version number that
# disagree
# --------------------------------------------------------------------
#
# `with_foreign_lineage_db` above builds one of these for `notes`. What
# follows generalises it, because #162 is the same disagreement applied
# to every remaining step: take a file the migration has already brought
# fully current, remove exactly the thing one step creates, and stamp a
# `user_version` that says the step is long done.
#
# The number is passed in rather than fixed, and both values are real. 8
# is what history-153 stamped before it rebased onto 10, and is *below*
# `CURRENT_VERSION`, so it is the case the old `version < N` guards would
# also have caught -- worth keeping, because it says the rewrite did not
# break the ordinary path.
# 13 is above every number this tree knows about, which is what the next
# branch cut from here produces, and it is the case a `version < N` guard
# skips in silence.
#
# It was 12 until #116 took that number for the `dictionary` table, and
# moving it was the whole cost of the bump: a fixture stamped at
# `CURRENT_VERSION` is not overstamped at all, so every example below
# would have gone on passing while quietly testing the ordinary path
# twice. Whoever takes 13 has to move it again -- which is the price of
# writing "above everything" as a literal, and cheaper than the
# alternative of computing it from `CURRENT_VERSION`, since the point of
# these fixtures is to name a number a *future* branch will really
# stamp rather than to describe this one.

# One wound per step, named for the thing the step creates.
#
# Kept as data rather than written out per example because three of the
# examples below want *all* of them -- the negative fixture check, the
# `Migrate.run` flag in both directions, and the 8-against-13 comparison
# -- and a list that can drift out of step with the examples using it
# would quietly stop covering something.
WOUNDS = {
  "object store" => ["DROP TABLE merkle_roots", "DROP TABLE note_hashes",
                     "DROP TABLE object_edges", "DROP TABLE objects"],
  "title index"     => ["DROP INDEX notes_title_nocase_idx"],
  "blocks"          => ["DROP TABLE blocks"],
  "blocks_deferred" => ["DROP TABLE blocks_deferred"],
  "sqlar index"     => ["DROP INDEX sqlar_list_idx"],
  "dictionary"      => ["DROP TABLE dictionary"],
}

# What each wound is supposed to have removed from `sqlite_schema`, so
# the fixtures can be checked rather than believed. Triggers count: the
# three `blocks_materialise_*` go with the table they are on, and a v5
# that recreated the table without them would leave `notes.body` frozen
# at whatever it last said.
WOUNDED_OBJECTS = {
  "object store"    => %w[objects objects_size_idx object_edges note_hashes merkle_roots],
  "title index"     => %w[notes_title_nocase_idx],
  "blocks"          => %w[blocks blocks_materialise_ai blocks_materialise_au blocks_materialise_ad],
  "blocks_deferred" => %w[blocks_deferred],
  "sqlar index"     => %w[sqlar_list_idx],
  "dictionary"      => %w[dictionary],
}

# A raw handle on a `.burl`, for the damage a migration is supposed to
# repair. Deliberately not `Burl::Database`, which runs the migration on
# the way in and would undo the wound before the example got to look at
# it.
private def with_raw_db(path : String, &)
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# The 0.x fixture with a `user_version` some other lineage allocated
# written over it.
#
# A 0.x file carrying a high number is not a contradiction: the header
# integer defaults to 0 on every file written before it existed, and
# anything at all can be stamped over that -- by the branch that took the
# number, by a downgrade, by a restore. What it produces is the file the
# first two steps' guards were wrong about.
private def with_v0_db_stamped(version : Int32, &)
  with_v0_db do |path|
    with_raw_db(path) { |raw| raw.exec "PRAGMA user_version = #{version}" }
    yield path
  end
end

# A current `.burl` with `damage` applied to it and `version` stamped
# over the top.
#
# Built by wounding a file the migration has already finished with,
# rather than by hand-writing a fixture per step, for
# `with_foreign_lineage_db`'s reason: everything except the wound stays
# exactly what the current migration produces, so an example that fails
# afterwards has failed about the wound and nothing else.
private def with_wounded_db(version : Int32, damage : Array(String), &)
  with_v0_db do |path|
    Burl::Database.open(path).close

    with_raw_db(path) do |raw|
      damage.each { |sql| raw.exec sql }
      raw.exec "PRAGMA user_version = #{version}"
    end

    yield path
  end
end

# A current `.burl` holding a wikilink that resolves and is *not* bound,
# which is the state v2 exists to clear and which a blocks-era file is
# not supposed to have.
#
# Made by winding a bound link back rather than by planting an unbound
# one, because planting one is not possible through the API: `#create`
# binds what it can on the way in, and `#resync_referrers!` binds
# everything pointing at a title the moment that note appears. So the
# link is created bound and the id is then cut out of `blocks.text` --
# through the rows, so `blocks_materialise_au` rewrites `notes.body` and
# the file stays internally consistent. A wound straight into
# `notes.body` would be the very desynchronisation the example is
# checking for.
private def with_unbound_link_db(version : Int32, &)
  with_scratch_path do |path|
    target_id = ""
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      target_id = notes.create(nil, "Ghost", body: "boo").stable_id
      notes.create(nil, "Seer", body: "I see [[Ghost]] here.")
      db.save
    ensure
      db.close
    end

    with_raw_db(path) do |raw|
      raw.exec "UPDATE blocks SET text = replace(text, '::' || :id, '')", target_id
      raw.exec "PRAGMA user_version = #{version}"
    end

    yield path, target_id
  end
end

# Does this file's schema match a database created from `schema.sql`?
# Through `schema_of`, which normalises away the two differences a
# rebuild leaves that mean nothing.
private def should_match_a_fresh_schema(db : Burl::Database) : Nil
  with_scratch_path do |fresh_path|
    fresh = Burl::Database.create(fresh_path)
    begin
      schema_of(db.db).should eq(schema_of(fresh.db))
    ensure
      fresh.close
    end
  end
end

# Every note's `body` against the join of its `blocks` -- the invariant
# the materialising triggers exist to hold, and the one a migration step
# writing `notes.body` directly would break without raising.
private def blocks_spell_every_body(db : Burl::Database) : Nil
  notes = Burl::Notes.new(db.db)
  notes.all.each do |note|
    notes.blocks.text_of(note.id).should eq(note.body), "note #{note.id} (#{note.title})"
  end
end

# What SQLite says it will do with a query, flattened to one string.
private def query_plan(db : Burl::Database, sql : String) : String
  steps = [] of String
  db.db.query("EXPLAIN QUERY PLAN #{sql}") do |rs|
    rs.each do
      rs.read(Int64)
      rs.read(Int64)
      rs.read(Int64)
      steps << rs.read(String)
    end
  end
  steps.join(" ")
end

# `Migrate.run` against a plain handle, so an example can read the flag
# from the *first* pass. `Burl::Database.open` runs the migration on the
# way in and hands back a file that has already been repaired, which
# makes it useless for asking what the repair reported -- and that flag
# is what decides whether ADR-0011's lean tail gets rebuilt, so
# under-reporting it is a data-loss bug rather than an untidiness.
private def migrate_raw(path : String) : Bool
  with_raw_db(path) { |raw| Burl::Migrate.run(raw) }
end

describe Burl::Migrate do
  it "carries a 0.x database forward with every row intact" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # --- the notes themselves, ids and timestamps untouched
        all = notes.all.sort_by(&.id)
        all.map(&.id).should eq([1_i64, 2, 3, 4, 5, 6])
        all.map(&.title).should eq(["Welcome", "Styled", "Later", "Sooner", "Preface", "Awkward"])
        notes.find(3_i64).not_nil!.body.should eq("A note about pelicans.")
        notes.find(4_i64).not_nil!.format.should eq("plain")
        notes.find(2_i64).not_nil!.rich_spans.should eq("[{\"from\":0,\"to\":4,\"bold\":true}]")

        # --- sibling order, in its original sequence rather than by id
        notes.children(nil).map(&.title).should eq(["Preface", "Welcome", "Awkward"])
        notes.children(1_i64).map(&.title).should eq(["Sooner", "Later"])

        # --- links, both directions and both kinds
        scalar_i(db.db, "SELECT COUNT(*) FROM links").should eq(2)
        notes.backlinks(4_i64).map(&.id).should eq([1_i64])
        notes.tagged_with(1_i64).map(&.id).should eq([3_i64])

        # --- the small attachment, whose primary key encodes a note id
        scalar_i(db.db, "SELECT COUNT(*) FROM sqlar WHERE name = 'notes/3/plan.txt'").should eq(1)
        db.db.scalar("SELECT data FROM sqlar WHERE note_id = 3").as(Bytes).should eq("hello".to_slice)

        # --- the chunked one, all three tables of it
        scalar_i(db.db, "SELECT COUNT(*) FROM files").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM file_chunks").should eq(2)
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(1)

        # --- and the one with no blob at all
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(1)
      ensure
        db.close
      end
    end
  end

  it "gives every note a distinct 32-hex stable id" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        ids = Burl::Notes.new(db.db).all.map(&.stable_id)
        ids.size.should eq(6)
        ids.uniq.size.should eq(6)
        ids.each do |id|
          id.size.should eq(32)
          id.should match(/\A[0-9a-f]{32}\z/)
        end
      ensure
        db.close
      end
    end
  end

  it "gives a 0.x database a complete Merkle tree, not an empty store" do
    # A file that arrived on version 2 with no tree would work perfectly
    # until its first sync, where every note would look new. `#consistent?`
    # rehashes the whole thing from the rows and compares, so "the
    # migration built the tree" and "the tree describes these notes" are
    # one assertion rather than a count somebody has to keep updating.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.merkle.stored_root_hash.should_not be_nil
        notes.merkle.consistent?.should be_true
        scalar_i(db.db, "SELECT COUNT(*) FROM note_hashes").should eq(6)
        # Nothing is garbage yet: the migration writes exactly the tree it
        # then names, and one pass over it collects nothing.
        notes.merkle.garbage_count.should eq(0)
      ensure
        db.close
      end
    end
  end

  it "leaves the full-text index answering queries" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        # The index is explicitly rebuilt at the end of the migration.
        # Both halves of what it indexes are checked: a word only in a
        # body, and a word only in a title.
        notes.search("pelicans").map(&.id).should eq([3_i64])
        notes.search("Preface").map(&.id).should eq([5_i64])
        # And it is still *live* — a rebuild that left the triggers off
        # would satisfy the two lines above and silently stop indexing.
        notes.set_body(5_i64, "Now mentioning cormorants.")
        notes.search("cormorants").map(&.id).should eq([5_i64])
        notes.search("Read").should be_empty
      ensure
        db.close
      end
    end
  end

  it "leaves the migrated keys usable by the ordinary insert path" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        siblings = notes.children(1_i64)
        between = notes.sort_key_between(siblings[0].sort_key, siblings[1].sort_key, under: 1_i64)
        notes.create(1_i64, "Wedged in", sort_key: between)
        notes.children(1_i64).map(&.title).should eq(["Sooner", "Wedged in", "Later"])
      ensure
        db.close
      end
    end
  end

  it "leaves ON DELETE CASCADE working, which the rebuild had to turn off" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        # Note 4 owns a chunked attachment and has a child (2) which owns
        # a shortcut. Deleting it should take all of that with it — the
        # foreign keys were re-declared by the migration's own DDL and
        # re-enabled on the connection, and neither is visible until
        # something actually deletes.
        Burl::Notes.new(db.db).delete(4_i64)
        scalar_i(db.db, "SELECT COUNT(*) FROM notes").should eq(4)
        # `blocks` is the fifth table hanging off `notes` by
        # `ON DELETE CASCADE`, and the newest, so it is the one most
        # likely to be missed if the rebuild's foreign-key discipline
        # ever slips: notes 4 and 2 are gone, and so is every line of
        # them.
        scalar_i(db.db, "SELECT COUNT(*) FROM blocks WHERE note_id IN (2, 4)").should eq(0)
        scalar_i(db.db, "SELECT COUNT(*) FROM blocks WHERE note_id = 6").should be > 0
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(0)
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(0)
        # `note_files_gc_delete` fires on the cascade too, which is what
        # takes the blob itself.
        scalar_i(db.db, "SELECT COUNT(*) FROM files").should eq(0)
      ensure
        db.close
      end
    end
  end

  it "lands on exactly the schema a fresh database has" do
    with_v0_db do |path|
      migrated = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            # This is the drift guard. `Burl::Migrate` writes each step's
            # DDL out literally, because a migration has to keep producing
            # *its own* version even after schema.sql moves on — and a
            # literal copy is exactly the kind of thing that rots. If the
            # two ever disagree, this fails instead of a user's file.
            #
            # Against `CURRENT_VERSION` rather than a number, because the
            # claim is "these two agree", not "they are both 1". Pinning
            # the literal here would fail on every bump for no reason and
            # teach whoever bumps it to edit the assertion, which is the
            # habit that would eventually hide a real drift.
            schema_of(migrated.db).should eq(schema_of(fresh.db))
            scalar_i(migrated.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
            scalar_i(fresh.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
            # The v8 backfill, not just the v8 shape: the live root the
            # v5 rebuild published (through a table that had no `kind`
            # yet) has to come out the other side stamped `'live'`, or
            # the one-live index guards a row that is not there.
            migrated.db.query_one("SELECT kind FROM merkle_roots WHERE name = 'live'", as: String)
              .should eq("live")
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "is a no-op the second time, and on a database created current" do
    with_v0_db do |path|
      first = Burl::Database.open(path)
      before = Burl::Notes.new(first.db).all.map { |n| {n.id, n.stable_id, n.sort_key, n.body, n.updated_at} }.sort_by(&.[0])
      first.close

      second = Burl::Database.open(path)
      begin
        after = Burl::Notes.new(second.db).all.map { |n| {n.id, n.stable_id, n.sort_key, n.body, n.updated_at} }.sort_by(&.[0])
        # Stable ids are generated, so a second migration pass would be
        # visible here as new ones — which is the failure that matters,
        # since every `[[Text::id]]` link written between the two opens
        # would have been silently orphaned.
        #
        # Bodies are compared for the v2 half of the same question: a
        # second pass that appended a second id would show up here as a
        # link with two of them, which is text nothing can parse back.
        after.should eq(before)
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end

    with_test_db do |db|
      Burl::Migrate.run(db.db).should be_false
    end
  end

  it "binds a stable id into every wikilink that resolves (v2)" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        sooner = notes.find(4_i64).not_nil!

        # `Welcome`'s body said `[[Sooner]]` and now carries the id as
        # well. This is the last time a title is what binds a link.
        notes.find(1_i64).not_nil!.body
          .should eq("Start here, see [[Sooner::#{sooner.stable_id}]].")

        # And the link still means the same thing: a bound id resolves
        # to the note its title resolved to, by construction, so the
        # migration deliberately does not re-sync `links` and the row
        # that was already there is still right.
        notes.links_out(1_i64).map(&.id).should eq([4_i64])

        # A rename now leaves that link alone, which is the whole point
        # of having run the pass.
        notes.rename(4_i64, "Much later")
        notes.links_out(1_i64).map(&.id).should eq([4_i64])
      ensure
        db.close
      end
    end
  end

  it "leaves an unresolvable link, and a body with none, exactly as they were" do
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.find(5_i64).not_nil!.body
          .should eq("Read me first, then [[No such note]].")
        # And a body with no links in it at all is not rewritten either.
        notes.find(3_i64).not_nil!.body.should eq("A note about pelicans.")
      ensure
        db.close
      end
    end
  end

  it "does not restamp updated_at on the notes it rewrites" do
    with_v0_db do |path|
      before = nil.as(String?)
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        before = raw.scalar("SELECT updated_at FROM notes WHERE id = 1").as(String)
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        # The v1 rebuild copied timestamps across because its triggers
        # were dropped with the table; v2 rewrites bodies with
        # `notes_set_updated_at` live, so it has to put them back
        # itself. A migration that made every note in somebody's file
        # report itself as modified today would be a visible change
        # made by an invisible one.
        Burl::Notes.new(db.db).find(1_i64).not_nil!.updated_at.should eq(before)
      ensure
        db.close
      end
    end
  end

  it "gives every note blocks that spell exactly the body it had (v5)" do
    # **The one that damages a file rather than a feature.** The v5 step
    # splits every body in the database, and a split that is not lossless
    # rewrites somebody's prose with nothing raising anywhere -- the note
    # simply comes back with its blank lines gone. So the assertion is
    # byte equality on the awkward note, not a shape check.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        awkward = "First line\n\n\nFourth line\n   \n"
        notes.find(6_i64).not_nil!.body.should eq(awkward)
        notes.blocks.text_of(6_i64).should eq(awkward)
        # Six lines: the trailing newline is a sixth, empty block rather
        # than an absence, and the whitespace-only line is its own block
        # rather than being trimmed away.
        notes.blocks.of(6_i64).map(&.text)
          .should eq(["First line", "", "", "Fourth line", "   ", ""])

        # Every note, not only the interesting one.
        notes.blocks.desynchronised.should be_empty
        notes.all.each do |note|
          notes.blocks.count(note.id).should be > 0
        end
      ensure
        db.close
      end
    end
  end

  it "does not restamp updated_at while seeding blocks (v5)" do
    # The seeding runs *before* the materialising triggers are created,
    # precisely so the migration writes no `notes.body` and therefore
    # never fires `notes_set_updated_at`. Get that order wrong and every
    # note in somebody's file comes back claiming it was modified the day
    # they upgraded.
    with_v0_db do |path|
      before = {} of Int64 => String
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.query("SELECT id, updated_at FROM notes") do |rs|
          rs.each { before[rs.read(Int64)] = rs.read(String) }
        end
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).all.each do |note|
          note.updated_at.should eq(before[note.id]), "note #{note.id}"
        end
      ensure
        db.close
      end
    end
  end

  it "rehashes into burl-note-v2, leaving the v1 objects for the collector (v5)" do
    # The serialisation bump. What makes it a supported change rather than
    # a breaking one is that nothing has to *read* the old objects: they
    # become unreachable the moment the tree is rehashed, and `#gc!` walks
    # `object_edges` rather than parsing bodies -- which is exactly the
    # property that table was introduced to have, arriving at the first
    # version bump as its comment predicted.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.merkle.consistent?.should be_true

        root = notes.merkle.stored_root_hash.not_nil!
        top = notes.merkle.note_object(notes.merkle.root_children(root).first)
        # A v2 object: blocks in place of a body, and the text still
        # reachable through them.
        top.blocks.should_not be_empty
        notes.merkle.body_of(top).should eq(notes.find(top_id(notes, top.stable_id)).not_nil!.body)

        # Objects of all three kinds, and no v1 note object left alive.
        kinds = [] of String
        db.db.query("SELECT DISTINCT kind FROM objects ORDER BY kind") do |rs|
          rs.each { kinds << rs.read(String) }
        end
        kinds.should eq(["block", "note", "root"])
        scalar_i(db.db, "SELECT COUNT(*) FROM objects WHERE body LIKE '%burl-note-v1%'").should eq(0)
      ensure
        db.close
      end
    end
  end

  it "leaves the file a valid polyglot, not a bare SQLite database" do
    with_v0_db do |path|
      # A migration is a write, and ADR-0011's iron rule is that any write
      # which grows the database clobbers the ZIP lean tail. `Database.open`
      # saves after migrating for exactly this reason; without it the file
      # would open fine forever and `unzip` would hand back nothing.
      db = Burl::Database.open(path)
      db.close
      bytes = File.read(path).to_slice
      String.new(bytes[0, 15]).should eq("SQLite format 3")
      # The lean tail's end-of-central-directory record.
      bytes.size.should be > 22
      String.new(bytes[bytes.size - 22, 4]).should eq("PK\x05\x06")
    end
  end

  # v6, and asserted through the planner rather than through
  # `sqlite_schema`. "The index exists" is the weaker claim: an index that
  # is present but not chosen leaves ticket #65's 44 ms exactly where it
  # was, and the schema drift guard above already covers mere existence by
  # comparing against a fresh database.
  it "leaves a migrated file's attachment list answered by a covering index (v6)" do
    with_v0_db do |path|
      migrated = Burl::Database.open(path)
      begin
        details = [] of String
        migrated.db.query("EXPLAIN QUERY PLAN #{Burl::Attachments::LIST_SQL}", 1) do |rs|
          rs.each do
            rs.read(Int64)
            rs.read(Int64)
            rs.read(Int64)
            details << rs.read(String)
          end
        end

        sqlar_step = details.find(&.includes?("sqlar"))
        sqlar_step.should_not be_nil
        sqlar_step.not_nil!.should contain("USING COVERING INDEX sqlar_list_idx")
      ensure
        migrated.close
      end
    end
  end

  # --- ticket #160: the step whose guard is a probe ---------------------
  #
  # These are the examples the schema analysis behind #160 exists for, and
  # the regression they stand against is a user quietly losing a column.
  # `Migrate.run` keys on `PRAGMA user_version`, two unpushed lineages
  # have already allocated numbers off master's line and stamped them into
  # `.burl` files in daily use, and a step guarded on the number alone
  # skips such a file in silence -- nothing errors, the column simply
  # never appears, and the probe that would have caught it usually lives
  # *inside* the step, behind the guard that skipped it.

  it "sets up the foreign-lineage fixture as a file genuinely missing the column" do
    # The negative half, asserted rather than assumed. Without this the
    # examples below could pass against a fixture that already had
    # `extension`, which is exactly how a migration spec rots into
    # proving nothing.
    with_foreign_lineage_db(8) do |path|
      notes_ddl(path).should_not contain("extension")
      notes_ddl(path).should_not contain("code")
      user_version(path).should eq(8)
    end
  end

  it "migrates a file another lineage stamped to 8 (v9)" do
    # 8 is not hypothetical: it is what history-153's `merkle_roots.kind`
    # step writes, into the two playground databases. Such a file is
    # below 9 and so would be caught by the number as well -- this is the
    # realistic case rather than the strict one, and it is here because
    # realistic is what reaches users first.
    with_foreign_lineage_db(8) do |path|
      db = Burl::Database.open(path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema_of(db.db).should eq(schema_of(fresh.db))
          ensure
            fresh.close
          end
        end
        Burl::Notes.new(db.db).find(1_i64).not_nil!.extension.should be_nil
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "migrates a file another lineage stamped past 9, which the number alone would skip (v9)" do
    # **The one this ticket's design exists for.** At 13 the header says
    # "already done" and the schema says otherwise, which is precisely the
    # disagreement a parallel lineage produces. Guarded on `version < 9`
    # alone this example fails by leaving the file exactly as it was --
    # no column, no fifth format, and nothing raising anywhere.
    with_foreign_lineage_db(FOREIGN_VERSION) do |path|
      before = notes_ddl(path)

      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # Both halves of the step, since both ride the one rebuild.
        notes.find(1_i64).not_nil!.extension.should be_nil
        coded = notes.create(nil, "main.cr", body: "def greet\n  puts 1\nend",
          format: "code", extension: ".cr")
        coded.format.should eq("code")
        coded.extension.should eq(".cr")

        # And the table is the current one, not merely one with a column
        # bolted on: the CHECK, the column order and the triggers all
        # have to match what a fresh database has.
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            schema_of(db.db).should eq(schema_of(fresh.db))
          ensure
            fresh.close
          end
        end
      ensure
        db.close
      end

      notes_ddl(path).should_not eq(before)
      # The version is **not** dragged back to 9. `Migrate.run` stamps
      # only when it is moving forward, so a file another lineage carried
      # to 13 keeps 13 -- the step ran because the schema needed it, and
      # the number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)
    end
  end

  it "runs the v9 step once, on a file that then reports nothing to do" do
    with_foreign_lineage_db(13) do |path|
      Burl::Database.open(path).close
      second = Burl::Database.open(path)
      begin
        # The probe answers "already there" on the second pass exactly as
        # the number would have, which is what makes it safe to lead
        # with: a probe-guarded step is idempotent, not merely
        # order-independent.
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "keeps every note's updated_at, rows and index across the v9 rebuild" do
    # The rebuild copies rows into a table with no triggers on it yet, so
    # nothing fires `notes_set_updated_at`. Same assertion v1 and v5
    # carry, and for the same reason: a migration that made every note in
    # somebody's file report itself as modified today would be a visible
    # change made by an invisible one.
    with_foreign_lineage_db(13) do |path|
      before = {} of Int64 => String
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.query("SELECT id, updated_at FROM notes") do |rs|
          rs.each { before[rs.read(Int64)] = rs.read(String) }
        end
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        notes.all.each { |note| note.updated_at.should eq(before[note.id]), "note #{note.id}" }
        # And every row is still there, with its links and attachments --
        # `notes` is the target of five cascades and this step drops it.
        notes.all.size.should eq(6)
        scalar_i(db.db, "SELECT COUNT(*) FROM links").should eq(2)
        scalar_i(db.db, "SELECT COUNT(*) FROM sqlar").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM note_files").should eq(1)
        scalar_i(db.db, "SELECT COUNT(*) FROM shortcuts").should eq(1)
        # The tree still describes the rows: the rebuild preserved every
        # value `Merkle.serialize_note` reads.
        notes.merkle.consistent?.should be_true
        # And the search index survived being pointed at a table that was
        # dropped and recreated underneath it.
        notes.search("pelicans").map(&.id).should eq([3_i64])
      ensure
        db.close
      end
    end
  end

  it "moves updated_at when an extension is set, the way a format change does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "main.cr", body: "puts 1", format: "code")
      before = note.updated_at
      # `notes_set_updated_at` gained `extension` in its UPDATE OF list
      # with this step. Giving a note a language is a change to the note,
      # exactly as changing its format is.
      sleep 5.milliseconds
      notes.set_extension(note.id, ".cr")
      after = notes.find(note.id).not_nil!
      after.extension.should eq(".cr")
      after.updated_at.should_not eq(before)
    end
  end

  # --- ticket #195: the checkpoint kind, guarded the same way ------------
  #
  # ADR-0026's proposed fourth kind widens `merkle_roots.kind`'s CHECK a
  # second time, and #162's argument applies unchanged: the guard has to
  # ask the schema whether `'checkpoint'` is admitted, not compare
  # `PRAGMA user_version` against a number, or a file another lineage has
  # already carried past `CURRENT_VERSION` would reach this step and be
  # skipped in silence -- the exact failure #160's examples exist for,
  # aimed at the table #149's own step widened first.

  it "sets up the pre-checkpoint fixture as a file genuinely missing the value" do
    # The negative half, asserted rather than assumed -- without it the
    # examples below could pass against a fixture whose CHECK already
    # admitted 'checkpoint'.
    with_pre_checkpoint_db(10) do |path|
      merkle_roots_ddl(path).should_not contain("checkpoint")
      merkle_roots_ddl(path).should contain("'live', 'pin', 'history'")
      user_version(path).should eq(10)
    end
  end

  it "migrates a file another lineage stamped to 10 (v11)" do
    # Below `CURRENT_VERSION`, so the number alone would also catch this
    # -- the realistic case, since 10 is what #149's own step stamps.
    with_pre_checkpoint_db(10) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        # The rebuild preserved the row the earlier steps wrote, not
        # merely produced a table shaped like a fresh one's.
        db.db.query_one("SELECT kind FROM merkle_roots WHERE name = 'live'", as: String)
          .should eq("live")
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "migrates a file another lineage stamped past 11, which the number alone would skip (v11)" do
    # The case this ticket's design exists for: at 15 the header says
    # "already done" and the CHECK says otherwise. Guarded on
    # `version < 11` alone this example fails by leaving the CHECK
    # exactly as it was -- no 'checkpoint', and nothing raising anywhere.
    with_pre_checkpoint_db(FOREIGN_VERSION) do |path|
      before = merkle_roots_ddl(path)

      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        # Both halves of the step, since both ride the one rebuild: a
        # value that was never legal still is not, and the new value is
        # accepted. One bound query text for both, reused rather than
        # written out twice with different literals inlined -- a failed
        # `exec` leaves SQLite3's cached prepared statement in an error
        # state until something re-binds and re-runs it, and a second
        # call through the identical text is what resets that state
        # before `db.close` below would otherwise re-raise it while
        # finalizing a statement nothing ever cleared.
        insert = "INSERT INTO merkle_roots (name, hash, kind) " \
                 "SELECT :name, hash, :kind FROM merkle_roots WHERE name = 'live'"
        expect_raises(SQLite3::Exception) { db.db.exec(insert, "garbage", "not-a-real-kind") }
        db.db.exec(insert, "a-checkpoint", "checkpoint")
        db.db.query_one("SELECT kind FROM merkle_roots WHERE name = 'a-checkpoint'", as: String)
          .should eq("checkpoint")
      ensure
        db.close
      end

      merkle_roots_ddl(path).should_not eq(before)
      # Not dragged back to 11: a file another lineage carried past
      # everything this build stamps keeps its number, because the step
      # ran off the schema and the number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)
    end
  end

  it "runs the v11 step once, on a file that then reports nothing to do" do
    with_pre_checkpoint_db(15) do |path|
      Burl::Database.open(path).close
      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "keeps every existing merkle_roots row across the v11 rebuild" do
    with_pre_checkpoint_db(10) do |path|
      before = [] of {String, String, String, String?}
      with_raw_db(path) do |raw|
        raw.query("SELECT name, hash, kind, reason FROM merkle_roots ORDER BY name") do |rs|
          rs.each { before << {rs.read(String), hash_hex(rs.read(Bytes)), rs.read(String), rs.read(String?)} }
        end
      end
      before.should_not be_empty

      db = Burl::Database.open(path)
      begin
        after = [] of {String, String, String, String?}
        db.db.query("SELECT name, hash, kind, reason FROM merkle_roots ORDER BY name") do |rs|
          rs.each { after << {rs.read(String), hash_hex(rs.read(Bytes)), rs.read(String), rs.read(String?)} }
        end
        after.should eq(before)
      ensure
        db.close
      end
    end
  end

  it "sets up the pre-v3 fixture as a file whose tree is genuinely burl-note-v2" do
    # The negative half, the way the #160 examples have one. Without it
    # the two below could pass against a fixture that was already v3 --
    # and they would pass *loudly*, since a rehash of an already-current
    # tree changes nothing and asserts happily.
    with_pre_v3_tree_db do |(path, v2_root)|
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        live_note_tags(raw).should eq(Set{"12:burl-note-v2,"})
        hash_hex(raw.scalar("SELECT hash FROM merkle_roots WHERE name = 'live'").as(Bytes)).should eq(v2_root)
        # And the extension really is there and really is outside those
        # hashes -- which is ticket #169 in one line. The v2 bytes for
        # this note are the bytes the same note without an extension
        # would have hashed to.
        raw.scalar("SELECT extension FROM notes WHERE id = 4").should eq("cr")
      ensure
        raw.close
      end
    end
  end

  it "sets up the mixed fixture so the old guard would have passed it (#439)" do
    # The negative half, on the example above's own argument. Without it
    # the example below could pass against a fixture that was entirely
    # v2 -- which the *old* guard also rehashes, so it would prove
    # nothing about the change.
    with_mixed_v2_tree_db do |(path, mixed_root, kept)|
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        # Genuinely mixed: both tags are reachable from the live root.
        live_note_tags(raw).should eq(Set{"12:burl-note-v2,", current_note_tag})
        # And the one the old guard sampled -- its query, verbatim -- is
        # the current one, so it answered "current" and skipped the
        # rehash on a tree four fifths stale.
        # **The hash comes back from the query rather than from
        # `Merkle.digest(body)` (#542).** Since `burl-note-v5` an
        # object is stored under the digest of its *preimage* -- its
        # body followed by its edges -- so hashing the body alone names
        # nothing, and `note_hashes WHERE hash = ...` came back empty
        # rather than wrong. The edge already carries the hash this is
        # about; taking it from there is both correct and one query
        # shorter.
        sampled_hash, sampled = raw.query_one(<<-SQL, Burl::Merkle::LIVE_ROOT, as: {Bytes, String})
          SELECT o.hash, o.body
            FROM merkle_roots r
            JOIN object_edges e ON e.parent_hash = r.hash
            JOIN objects o ON o.hash = e.child_hash AND o.kind = 'note'
           WHERE r.name = :name
           ORDER BY e.seq
           LIMIT 1
          SQL
        sampled[0, 16].should eq(current_note_tag)
        raw.scalar("SELECT stable_id FROM notes WHERE id = (SELECT note_id FROM note_hashes WHERE hash = ?)",
          sampled_hash).should eq(kept)
        hash_hex(raw.scalar("SELECT hash FROM merkle_roots WHERE name = 'live'").as(Bytes)).should eq(mixed_root)

        # Every note but the sampled one, and one of them two levels down -- a depth no
        # query over the live root's *direct* children reaches, which is
        # why the fix walks rather than widening the sample.
        stale_count = raw.scalar(<<-SQL, Burl::Merkle::LIVE_ROOT, "#{current_note_tag}%").as(Int64)
          WITH RECURSIVE reachable(hash) AS (
              SELECT hash FROM merkle_roots WHERE name = :name
              UNION
              SELECT e.child_hash FROM object_edges e JOIN reachable r ON e.parent_hash = r.hash
          )
          SELECT count(*) FROM reachable r JOIN objects o ON o.hash = r.hash
           WHERE o.kind = 'note' AND o.body NOT LIKE :prefix
          SQL
        # Derived, not counted by hand: every note but the sampled one.
        total = raw.scalar("SELECT count(*) FROM notes").as(Int64)
        stale_count.should eq(total - 1)
        total.should be > 2
      ensure
        raw.close
      end
    end
  end

  it "rehashes a tree whose stale notes the old sample never reached (#439)" do
    # The finding the probe exists to produce and could not. It asked
    # one note of five what serialisation the tree was in; it now asks
    # whether a counterexample exists among every note the live root
    # reaches.
    with_mixed_v2_tree_db do |(path, mixed_root, _kept)|
      db = Burl::Database.open(path)
      begin
        live_note_tags(db.db).should eq(current_live_tags(db.db))
        # The root moved too. A step that wrote new objects and left
        # `merkle_roots` pointing at the old ones would satisfy the
        # line above on its own.
        hash_hex(db.db.scalar("SELECT hash FROM merkle_roots WHERE name = 'live'").as(Bytes)).should_not eq(mixed_root)
        db.merkle.consistent?.should be_true
        # And the notes are all still there, which is what says the
        # rehash rebuilt the tree rather than truncating it.
        Burl::Notes.new(db.db).all.map(&.title).sort
          .should eq(["Awkward", "Later", "Preface", "Sooner", "Styled", "Welcome"])
      ensure
        db.close
      end
    end
  end

  it "rehashes when only a nested note is stale, which no direct-child query reaches (#439)" do
    # The example that separates the fix from the narrowing that looks
    # like it. Every note object the live root names *directly* is
    # current here, so an `EXISTS` over the root's own children -- the
    # obvious widening of the old sample, and the one #439 suggests --
    # still answers "current" and still skips the rehash.
    with_nested_v2_tree_db do |(path, mixed_root, deep)|
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        # The fixture's whole point, asserted rather than described:
        # nothing the root points at directly is stale.
        direct_stale = raw.scalar(<<-SQL, Burl::Merkle::LIVE_ROOT, "#{current_note_tag}%").as(Int64)
          SELECT count(*)
            FROM merkle_roots r
            JOIN object_edges e ON e.parent_hash = r.hash
            JOIN objects o ON o.hash = e.child_hash AND o.kind = 'note'
           WHERE r.name = :name AND o.body NOT LIKE :prefix
          SQL
        direct_stale.should eq(0)
        # And exactly one note in the whole reachable tree is stale.
        live_note_tags(raw).should eq(Set{"12:burl-note-v2,", current_note_tag})
        raw.scalar("SELECT count(*) FROM notes WHERE stable_id = ?", deep).should eq(1)
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        live_note_tags(db.db).should eq(current_live_tags(db.db))
        hash_hex(db.db.scalar("SELECT hash FROM merkle_roots WHERE name = 'live'").as(Bytes)).should_not eq(mixed_root)
        db.merkle.consistent?.should be_true
      ensure
        db.close
      end
    end
  end

  it "rehashes a burl-note-v2 tree into v3 on open (#169)" do
    with_pre_v3_tree_db do |(path, v2_root)|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)

        # Every note object the live root reaches is v3, and the root
        # moved -- the second half matters on its own, because a step
        # that wrote new objects and left `merkle_roots` pointing at the
        # old ones would satisfy the first.
        live_note_tags(db.db).should eq(current_live_tags(db.db))
        notes.merkle.stored_root_hash.should_not eq(v2_root)

        # The rehash is the whole file, not the notes that happen to have
        # an extension: a child's hash is inside its parent's, so one
        # note moving moves every ancestor and the root.
        notes.merkle.consistent?.should be_true
        notes.merkle.stale_notes.should be_empty

        # **The old generation is GONE, and this assertion used to say
        # the exact opposite** (#563, Paul 2026-09-24). It read:
        #
        #     The old generation is still there, unreachable, waiting
        #     for `Merkle#gc!` -- `to_v5` left `burl-note-v1` objects
        #     the same way and for the same reason
        #
        # -- and it was accurate about the code and is the policy that
        # produced the crash. Leaving a superseded object in the store
        # leaves something `.parse_note` refuses, and every reader that
        # reaches one raises past every rescue. So ADR-0016 rule 4 is
        # enforced at every bump now, not only at migration 21, and the
        # rehash above is followed by a drop.
        #
        # It is quoted rather than deleted because this is the second
        # half of the answer to "how did old-tag objects come to exist
        # in a migrated file": the migration kept them **by design**,
        # and this example is where that design was written down.
        scalar_i(db.db, "SELECT COUNT(*) FROM objects WHERE body LIKE '12:burl-note-v2,%'")
          .should eq 0
      ensure
        db.close
      end
    end
  end

  it "lands on exactly the hashes a fresh build produces, not merely on v3" do
    # The hash half of "lands on exactly the schema a fresh database
    # has". That example compares `sqlite_schema` against a
    # `Database.create`; a rehash changes no schema at all, so the
    # equivalent claim has to be made about the object store -- and the
    # only honest way to make it is to build the same notes into a second
    # database from scratch and compare the root hash.
    #
    # `#restore` rather than `#create`, because a hash is over portable
    # identity: the stable ids and the *block* stable ids have to be the
    # same ones, or the two trees would legitimately differ and this
    # would be asserting nothing.
    with_pre_v3_tree_db do |(path, _)|
      migrated = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(migrated.db)
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            planted = Burl::Notes.new(fresh.db)
            # Parents before children: `#restore` inserts a row that
            # names its parent, and neither `id` nor `sort_key` order
            # guarantees the parent has arrived. Levels, driven off the
            # rows themselves, does.
            remaining = notes.all
            done = Set(Int64).new
            until remaining.empty?
              ready, remaining = remaining.partition { |n| n.parent_id.nil? || done.includes?(n.parent_id) }
              fail "the fixture has a cycle or an orphan" if ready.empty?
              ready.each do |note|
                planted.restore(note, blocks: notes.blocks.of(note.id))
                done << note.id
              end
            end
            # **Attachments too, since #60.** The v0 fixture carries a
            # `sqlar` row on note 3 and a `note_files` link, and both
            # are inside the note hash now -- so a fresh build without
            # them would legitimately differ and this example would be
            # asserting that the rehash is wrong.
            #
            # It is also the strongest thing this example says: the
            # roots agree only when the attachments agree, which is #60
            # working rather than a fixture detail.
            notes.all.each do |note|
              planted_note = planted.all.find { |n| n.stable_id == note.stable_id }.not_nil!
              migrated.db.query(<<-SQL, note.id) do |rs|
                SELECT filename, mime_type, sz, data, content_hash FROM sqlar WHERE note_id = :id
                SQL
                rs.each do
                  filename, mime, sz, data, content_hash =
                    rs.read(String), rs.read(String?), rs.read(Int64), rs.read(Bytes), rs.read(String)
                  fresh.db.exec(<<-SQL, planted_note.id, filename, mime, sz, data, content_hash)
                    INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data, content_hash)
                    VALUES ('notes/' || :note_id || '/' || :filename, :note_id, :filename,
                            :mime_type, :sz, :data, :content_hash)
                    SQL
                end
              end
            end
            # Tier 2 as well: the fixture links note 4 to a `files` row,
            # and `files.content_hash` plus the link's `role` are inside
            # the note hash since #60.
            migrated.db.query("SELECT id, content_hash, name_hint, mime, size_raw, size_stored, codec FROM files") do |rs|
              rs.each do
                fresh.db.exec(<<-SQL, rs.read(Int64), rs.read(String), rs.read(String),
                  INSERT INTO files (id, content_hash, name_hint, mime, size_raw, size_stored, codec)
                  VALUES (?, ?, ?, ?, ?, ?, ?)
                  SQL
                  rs.read(String?), rs.read(Int64), rs.read(Int64), rs.read(String))
              end
            end
            migrated.db.query("SELECT note_id, file_id, role, filename FROM note_files") do |rs|
              rs.each do
                source_note_id, file_id, role, filename = rs.read(Int64), rs.read(Int64), rs.read(String), rs.read(String)
                source_sid = notes.find(source_note_id).not_nil!.stable_id
                target = planted.all.find { |n| n.stable_id == source_sid }.not_nil!
                fresh.db.exec "INSERT INTO note_files (note_id, file_id, role, filename) VALUES (?, ?, ?, ?)",
                  target.id, file_id, role, filename
              end
            end
            # Tier 3, and the fixture happens to carry one of each kind
            # -- so once this passes it is asserting that **all three**
            # are inside the note hash, which is #60's whole claim.
            migrated.db.query("SELECT note_id, filename, external_path FROM shortcuts") do |rs|
              rs.each do
                source_note_id, filename, external_path = rs.read(Int64), rs.read(String), rs.read(String)
                source_sid = notes.find(source_note_id).not_nil!.stable_id
                target = planted.all.find { |n| n.stable_id == source_sid }.not_nil!
                fresh.db.exec "INSERT INTO shortcuts (note_id, filename, external_path) VALUES (?, ?, ?)",
                  target.id, filename, external_path
              end
            end
            planted.merkle.rebuild!
            planted.merkle.consistent?.should be_true
            planted.merkle.stored_root_hash.should eq(notes.merkle.stored_root_hash)
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "does not rehash a file that is already v3, on the second open" do
    # The guard is a probe on the note tag, so this is the assertion that
    # it can say "no" -- without it the step would rebuild the whole tree
    # on every open of every file, and `Database.open` would save after
    # each one because a migration is a write.
    with_pre_v3_tree_db do |(path, _)|
      first = Burl::Database.open(path)
      after_rehash = Burl::Notes.new(first.db).merkle.stored_root_hash
      first.close

      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
        Burl::Notes.new(second.db).merkle.stored_root_hash.should eq(after_rehash)
      ensure
        second.close
      end
    end
  end

  # --- ticket #162: every step probes, not only step 9 ------------------
  #
  # #160 widened one guard and its examples above prove that one step.
  # This is the same proof for the rest of them, and the reason it is
  # worth six more fixtures rather than one is that the failure has no
  # symptom: a step skipped on a number does not raise, does not log and
  # does not leave a mark. The only way to catch it is to build the file
  # it happens on.
  #
  # Every example below therefore comes in the shape #160 established --
  # a file wound back to before one step, carrying a `user_version` that
  # says the step is long done, plus a negative example asserting the
  # fixture really is missing the thing. Without that last one the rest
  # can pass against a file that never needed the step.

  it "sets up the wound fixtures as files genuinely missing the thing" do
    # The negative half for all six at once. `with_wounded_db` builds
    # these by damaging a file the migration has already finished with,
    # so the risk this stands against is a wound that silently did
    # nothing -- a `DROP INDEX` naming an index that was renamed, say,
    # after which every example below passes while proving nothing.
    WOUNDS.each do |name, damage|
      with_wounded_db(FOREIGN_VERSION, damage) do |path|
        names = WOUNDED_OBJECTS[name].map { |object| "'#{object}'" }.join(",")
        with_raw_db(path) do |raw|
          raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name IN (#{names})")
            .as(Int64).should eq(0), name
        end
        user_version(path).should eq(FOREIGN_VERSION)
      end
    end
  end

  it "gives a 0.x file stamped past 9 its stable ids and its keys (v1)" do
    # v1's guard was `version < 1 && !stable_id_column?`. A 0.x file
    # another lineage stamped is not a contradiction in terms: the
    # number lives in the header and a `.burl` that predates the header
    # reads 0, so anything at all can be written over it -- by a
    # downgrade, by a restore, or by the branch that took the number.
    # On such a file the old guard skipped v1, and the *next* step then
    # asked for the `stable_id` column it had declined to add.
    with_v0_db_stamped(FOREIGN_VERSION) do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        all = notes.all
        all.size.should eq(6)
        all.map(&.stable_id).uniq.size.should eq(6)
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end
      # Not dragged back to 9: the steps ran because the schema needed
      # them, and the number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)
    end
  end

  it "binds a 0.x file's wikilinks when it is stamped past 2 (v2)" do
    with_v0_db_stamped(FOREIGN_VERSION) do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        sooner = notes.all.find { |note| note.title == "Sooner" }.not_nil!
        welcome = notes.all.find { |note| note.title == "Welcome" }.not_nil!
        welcome.body.should eq("Start here, see [[Sooner::#{sooner.stable_id}]].")
        # And the link that resolves to nothing is still exactly as
        # typed, at this version as at any other.
        notes.all.find { |note| note.title == "Preface" }.not_nil!
          .body.should eq("Read me first, then [[No such note]].")
      ensure
        db.close
      end
    end
  end

  it "leaves a blocks-era file's bodies alone at a version v2 would run at (v2)" do
    # The other direction, and the one that says why v2's guard is not
    # simply "run it always". At version 1 the *number* says v2 is due.
    # The file is a current one, so `notes.body` is a
    # trigger-maintained concatenation of `blocks.text` -- and v2 writes
    # `UPDATE notes SET body`, which would leave the column saying
    # `[[Ghost::<id>]]` while the rows it is derived from still said
    # `[[Ghost]]`. Nothing would raise. The next block edit on that note
    # re-materialises the body from the rows and the binding is gone.
    with_unbound_link_db(1) do |path, target_id|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        seer = notes.all.find { |note| note.title == "Seer" }.not_nil!
        seer.body.should eq("I see [[Ghost]] here.")
        seer.body.should_not contain(target_id)
        blocks_spell_every_body(db)
      ensure
        db.close
      end
    end
  end

  it "rebuilds an object store that is gone under a version saying it is there (v3)" do
    # **The live bug this ticket names.** The guard was
    # `version < 3 && !table?(conn, "objects")`, which short-circuits on
    # the number: a file at 3 or above with no `objects` skipped the
    # step, and then `#live_tree_current?` -- which answers "current" for
    # a file with no object store, because there is no tree to be stale
    # -- skipped the rebuild too. The file reached the end of `.run`
    # with no object store at all and nothing saying so.
    with_wounded_db(FOREIGN_VERSION, WOUNDS["object store"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)

        merkle = Burl::Notes.new(db.db).merkle
        merkle.stored_root_hash.should_not be_nil
        merkle.consistent?.should be_true
        dangling_object_refs(db).should be_empty

        # Rebuilt through v5's widened CHECK rather than left at v3's:
        # `#to_v3` creates `objects` in the shape version 3 had, which
        # `'block'` is not in, and `#to_v5`'s own probe is what notices.
        # One guard over the pair would have stopped at the first.
        db.db.scalar("SELECT COUNT(*) FROM objects WHERE kind = 'block'")
          .as(Int64).should be > 0
      ensure
        db.close
      end
      user_version(path).should eq(FOREIGN_VERSION)
    end
  end

  it "rebuilds a store whose objects table alone is gone, and clears what named it (v3)" do
    # The partial wound, which is the one with teeth: `object_edges`,
    # `note_hashes` and `merkle_roots` are still full of hashes naming
    # objects that no longer exist, and two of those columns are
    # `REFERENCES objects(hash)`. Recreating the table and stopping there
    # leaves `#check_foreign_keys` to refuse the whole migration.
    with_wounded_db(FOREIGN_VERSION, ["DROP TABLE objects"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        Burl::Notes.new(db.db).merkle.consistent?.should be_true
        dangling_object_refs(db).should be_empty
        # One root, and it is the live one: the purge took everything,
        # and the rebuild put back exactly what it could derive.
        db.db.scalar("SELECT COUNT(*) FROM merkle_roots").as(Int64).should eq(1)
        db.db.scalar("SELECT name FROM merkle_roots").as(String)
          .should eq(Burl::Merkle::LIVE_ROOT)
      ensure
        db.close
      end
    end
  end

  it "recreates one missing object-store table and rebuilds what it described (v3)" do
    # `note_hashes` alone, and the assertion that matters is the second
    # one rather than the first. Creating the table back is easy and is
    # not the repair: the file would then hold an *empty* `note_hashes`
    # under a live root pointing at note objects tagged `burl-note-v3`,
    # which `#live_tree_current?` reads as "already current". It would
    # open clean and describe nothing.
    with_wounded_db(FOREIGN_VERSION, ["DROP TABLE note_hashes"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        notes = Burl::Notes.new(db.db)
        db.db.scalar("SELECT COUNT(*) FROM note_hashes").as(Int64)
          .should eq(notes.all.size.to_i64)
        notes.merkle.consistent?.should be_true
      ensure
        db.close
      end
    end
  end

  it "recreates the title index under a version that says it exists (v4)" do
    with_wounded_db(FOREIGN_VERSION, WOUNDS["title index"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        # Not merely present but *used*, which is the whole of v4: an
        # index without the collation on it is invisible to the lookup,
        # and a spec that only counted rows in `sqlite_schema` could not
        # tell the two apart.
        query_plan(db, "SELECT stable_id FROM notes " \
                       "WHERE title = 'Sooner' COLLATE NOCASE ORDER BY id LIMIT 1")
          .should contain("notes_title_nocase_idx")
      ensure
        db.close
      end
    end
  end

  it "reseeds lost blocks and does not leave the old tree looking current (v5)" do
    with_wounded_db(FOREIGN_VERSION, WOUNDS["blocks"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        blocks_spell_every_body(db)

        notes = Burl::Notes.new(db.db)
        # The awkward body is in the shared fixture for exactly this: a
        # reseed that dropped blank lines would pass every other
        # assertion here.
        notes.all.find { |note| note.title == "Awkward" }.not_nil!
          .body.should eq("First line\n\n\nFourth line\n   \n")

        # And the tree agrees with the rows it was reseeded from. A
        # reseed mints new block `stable_id`s and new ordinals, both
        # inside `Merkle.serialize_note`, so every note's hash was wrong
        # the instant the blocks came back -- and the live root still
        # pointed at `burl-note-v3` objects, so the rehash step at the
        # end of `.run` would have found nothing to do.
        notes.merkle.consistent?.should be_true
        dangling_object_refs(db).should be_empty
      ensure
        db.close
      end
    end
  end

  it "recreates blocks_deferred without reseeding the blocks beside it (v5)" do
    # The third thing v5 creates, and the reason it is guarded on its
    # own: all three `blocks_materialise_*` triggers read this table, so
    # without it the next line anybody types raises `no such table`.
    # Guarding it together with `blocks` would mean either never
    # repairing it or re-seeding a `blocks` that already has rows, which
    # doubles every note -- so the assertion is both halves at once.
    with_wounded_db(FOREIGN_VERSION, WOUNDS["blocks_deferred"]) do |path|
      before = [] of String
      with_raw_db(path) do |raw|
        raw.query("SELECT stable_id FROM blocks ORDER BY id") do |rs|
          rs.each { before << rs.read(String) }
        end
      end
      before.should_not be_empty

      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)

        after = [] of String
        db.db.query("SELECT stable_id FROM blocks ORDER BY id") do |rs|
          rs.each { after << rs.read(String) }
        end
        after.should eq(before)

        # The table is back and the triggers can see it, which is the
        # only part of this a user would ever notice.
        notes = Burl::Notes.new(db.db)
        target = notes.all.find { |note| note.title == "Later" }.not_nil!
        notes.set_body(target.id, "rewritten\nin two lines")
        notes.find(target.id).not_nil!.body.should eq("rewritten\nin two lines")
      ensure
        db.close
      end
    end
  end

  it "recreates the attachment covering index under a version that says it exists (v6)" do
    with_wounded_db(FOREIGN_VERSION, WOUNDS["sqlar index"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end
    end
  end

  it "creates the personal dictionary under a version that says it exists (v12)" do
    with_wounded_db(FOREIGN_VERSION, WOUNDS["dictionary"]) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        # Present *and* usable, which for this table is the same
        # assertion twice only if the DDL is right: the `COLLATE NOCASE`
        # key is what makes the second call answer false, so a step that
        # created a plain `TEXT PRIMARY KEY` would match the schema
        # comparison above and fail here.
        dictionary = Burl::Dictionary.new(db.db)
        dictionary.learn("Ninjapanzer").should be_true
        dictionary.learn("ninjapanzer").should be_false
        dictionary.words.should eq(["Ninjapanzer"])
      ensure
        db.close
      end
      user_version(path).should eq(FOREIGN_VERSION)
    end
  end

  it "leaves the words in a dictionary alone at a version v12 would run at (v12)" do
    # The other direction, and the one with somebody's data in it. At 8
    # the number says v12 is due; the table is there and holds words. A
    # step that ran would raise on `CREATE TABLE`, and a step written to
    # dodge that with `DROP TABLE IF EXISTS` -- or one that "repaired"
    # by recreating -- would take the words with it, silently, on a file
    # whose only crime is a header integer from another lineage.
    with_wounded_db(8, [] of String) do |path|
      with_raw_db(path) do |raw|
        raw.exec "INSERT INTO dictionary (word) VALUES ('ninjapanzer')"
        raw.exec "INSERT INTO dictionary (word) VALUES ('Burl')"
      end

      db = Burl::Database.open(path)
      begin
        Burl::Dictionary.new(db.db).words.should eq(["Burl", "ninjapanzer"])
      ensure
        db.close
      end
    end
  end

  it "reports every repair, and reports nothing on the pass after it" do
    # Both directions of the flag, for every wound, because both are
    # bugs and only one of them is visible. `Database.open` turns this
    # into `database.save if Migrate.run(...)`, and ADR-0011's lean ZIP
    # tail has to be rebuilt after any write -- so a step that repairs a
    # file and reports false leaves the write inside a container that
    # says it is not there. Reporting true when nothing happened is
    # merely a wasted whole-file save, which is why the second assertion
    # is the cheaper one to get wrong and still worth making: it is what
    # says these steps are idempotent rather than merely
    # order-independent.
    WOUNDS.each do |name, damage|
      with_wounded_db(FOREIGN_VERSION, damage) do |path|
        migrate_raw(path).should be_true, name
        migrate_raw(path).should be_false, "#{name}, second pass"
      end
    end
  end

  it "brings a file at 13 to the same place a file at 8 lands, wound for wound" do
    # The realistic number beside the strict one. 8 is what history-153
    # stamps into the two playground databases and is *below*
    # `CURRENT_VERSION`, so the old `version < N` guards would have run
    # these steps too -- which makes this the example that says the
    # rewrite did not break the ordinary path while fixing the exotic
    # one. The two files differ in the header integer and nothing else,
    # so their schemas have to agree.
    WOUNDS.each do |name, damage|
      low = [] of {String, String, String?}
      with_wounded_db(8, damage) do |path|
        db = Burl::Database.open(path)
        begin
          low = schema_of(db.db)
        ensure
          db.close
        end
        # 8 is below 9, so this one *is* carried forward -- forward only,
        # which is the whole of what the stamp still does.
        user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
      end

      with_wounded_db(FOREIGN_VERSION, damage) do |path|
        db = Burl::Database.open(path)
        begin
          schema_of(db.db).should eq(low), name
        ensure
          db.close
        end
        user_version(path).should eq(FOREIGN_VERSION)
      end
    end
  end

  # --- ticket #121: the shaders table, guarded like everything else -----
  #
  # ADR-0023 §1. These run against `schema_v6.sql` rather than against the
  # v0 fixture, because "a file from the release before shaders opens
  # afterwards" is the claim, and a file that came in at 0 exercises six
  # other steps before it ever reaches this one.
  #
  # **The step was `#to_v7`, guarded `version < 7 && to_v7(conn)`, for the
  # forty-two commits this branch spent unmerged.** Master took 7, 8, 9,
  # 10, 11 and 12 in that time, so every `.burl` a recent master has
  # opened is stamped at least 12 -- and `12 < 7` is false. Left as
  # written, the step would have been skipped in silence on the majority
  # of real files: #160's failure exactly, on the lineage whose stamp is
  # the reason #160 was written. The last two examples here are that
  # specific regression, and they are the ones that would have caught it.

  it "sets up the pre-shaders fixture as a used file genuinely missing the table" do
    # The negative half, asserted rather than assumed -- without it the
    # five examples below could pass against a fixture that already had
    # `shaders`, which is how a migration spec rots into proving nothing.
    with_v6_db do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'shaders'")
          .as(Int64).should eq(0)
        # ...and genuinely *used*, which is the other half of what makes
        # it a stronger fixture than a schema with rows poked into it.
        raw.scalar("SELECT COUNT(*) FROM blocks").as(Int64).should be > 0
        raw.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name = 'live'").as(Int64).should eq(1)
        raw.scalar("SELECT icon FROM notes WHERE title = 'Later'").should eq("diamond")
      end
      user_version(path).should eq(6)
    end
  end

  it "gives a pre-shaders file the shaders table and leaves its rows alone (v13)" do
    with_v6_db do |path|
      db = Burl::Database.open(path)
      begin
        # `CURRENT_VERSION` rather than the literal 12, for the reason the
        # drift guard above spells out: pinning the number here would
        # fail on the next bump for no reason and teach whoever bumps it
        # to edit assertions. What makes this example v13-specific is the
        # `shaders` table below, not the integer.
        scalar_i(db.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)

        notes = Burl::Notes.new(db.db)
        notes.all.size.should eq(6)
        # The table arrives empty. A migration that *seeded* a default
        # shader would be ADR-0023's "the default is not one" undone in
        # the one place nobody would look for it.
        Burl::Shaders.new(db.db).count.should eq(0)

        # Nothing derived was disturbed. `to_v13` writes no row, so a tree
        # that stopped being consistent, or blocks that stopped spelling
        # their bodies, would mean the step touched something it has no
        # business touching.
        notes.merkle.consistent?.should be_true
        notes.blocks.desynchronised.should be_empty
        notes.search("pelicans").map(&.title).should eq(["Later"])
      ensure
        db.close
      end
    end
  end

  it "keeps an icon that names a shader the file has never held (v13)" do
    # The no-foreign-key decision, checked from the direction that would
    # actually break a user's file: every icon in a pre-shaders `.burl`
    # names a shader that does not exist, because there was nowhere to
    # put one. A `notes.icon REFERENCES shaders(name)` would make this
    # file unmigratable rather than merely unadorned.
    with_v6_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        wearer = notes.all.find { |n| n.title == "Later" }.not_nil!
        wearer.icon.should eq("diamond")
        # And it resolves to nothing, which is the caller's cue to draw
        # the text marker — the same fallback §2 lands a compile failure
        # on.
        Burl::Shaders.new(db.db).find("diamond").should be_nil
      ensure
        db.close
      end
    end
  end

  it "lands a pre-shaders file on exactly the schema a fresh database has (v13)" do
    # The drift guard again. `to_v13` writes its DDL out literally rather
    # than slicing it out of `Database::SCHEMA_SQL`, so the two copies of
    # `CREATE TABLE shaders` — and of `shaders_set_updated_at` — can
    # silently disagree. This is the example that would catch it, and it
    # is why the trigger needs no assertion of its own: SQLite drops a
    # trigger with the table it is on, so the fixture is missing both and
    # a comparison against a fresh schema covers both.
    with_v6_db do |path|
      migrated = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(migrated)
        scalar_i(migrated.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
      ensure
        migrated.close
      end
    end
  end

  it "rebuilds the lean tail for a pre-shaders file, since additive DDL still grows it (v13)" do
    # ADR-0011's iron rule, and ADR-0023's consequences paragraph made
    # into an assertion: a `CREATE TABLE` writes no row but does grow the
    # database, so `to_v13` has to report `true` and `Database.open` has
    # to save. The fixture is VACUUMed on the way out (see `with_v6_db`)
    # and therefore has no ZIP tail at all until that save happens, which
    # is what makes this a proof rather than a restatement.
    with_v6_db do |path|
      before = File.read(path).to_slice
      String.new(before[before.size - 22, 4]).should_not eq("PK\x05\x06")

      db = Burl::Database.open(path)
      db.close

      bytes = File.read(path).to_slice
      String.new(bytes[0, 15]).should eq("SQLite format 3")
      String.new(bytes[bytes.size - 22, 4]).should eq("PK\x05\x06")
    end
  end

  it "is a no-op the second time a pre-shaders file is opened (v13)" do
    with_v6_db do |path|
      first = Burl::Database.open(path)
      first.close

      second = Burl::Database.open(path)
      begin
        # Already stamped current *and* holding the table, so nothing
        # runs. The probe inside `to_v13` is what actually answers here;
        # see the two examples below for why it had to be the only thing
        # answering.
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "opens the schema 1.6.0 actually shipped, with nothing in it" do
    # `SCHEMA_V6_SQL`'s one job, and the reason the fixture file is still
    # in the tree. `with_v6_db` above builds a *used* file by winding a
    # current one back, which is the stronger fixture and is also, by
    # construction, a file whose schema this repo wrote today. This is
    # the other claim: the bytes a released burl actually put on disk
    # still open.
    #
    # Empty on purpose. A row is what the fixture above is for; what this
    # asks is whether the ladder from 6 to 12 runs at all against a
    # schema nobody has edited since it shipped.
    path = File.tempname("burl-spec-v6-schema", ".burl")
    begin
      replay_sql_script(SCHEMA_V6_SQL, into: path)
      user_version(path).should eq(6)

      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
        scalar_i(db.db, "PRAGMA user_version").should eq(Burl::Migrate::CURRENT_VERSION)
        Burl::Shaders.new(db.db).count.should eq(0)
      ensure
        db.close
      end
    ensure
      File.delete(path) if File.exists?(path)
    end
  end

  it "sets up the no-shaders fixture as a file genuinely missing the table" do
    # The negative half, asserted rather than assumed -- without it the
    # two examples below could pass against a fixture that already had
    # `shaders`, which is how a migration spec rots into proving nothing.
    with_wounded_db(11, ["DROP TABLE shaders"]) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'shaders'")
          .as(Int64).should eq(0)
      end
      user_version(path).should eq(11)
    end
  end

  it "gives a file already stamped 11 its shaders table (v13)" do
    # **The example the renumbering exists for**, and the one the branch's
    # original `version < 7 && to_v7(conn)` fails outright.
    #
    # 11 is not hypothetical and not chosen to be awkward: it is what
    # `CURRENT_VERSION` read on master for the whole of ticket #195, so it
    # is stamped into every `.burl` anybody has opened recently -- the
    # playgrounds, the render fixtures, the author's own notes. Under the
    # version guard this file tests `11 < 7`, skips, and arrives at the
    # end of `Migrate.run` with no `shaders` table, no error and no log
    # line. Under the probe it gets the table, because the schema is what
    # is asked.
    with_wounded_db(11, ["DROP TABLE shaders"]) do |path|
      db = Burl::Database.open(path)
      begin
        # The table is there, empty, and the file is otherwise a fresh
        # database's schema -- not merely a table bolted on. The trigger
        # rides the same guard, so this is what catches it going missing.
        Burl::Shaders.new(db.db).count.should eq(0)
        should_match_a_fresh_schema(db)

        # And it is a working table rather than a shape: a row goes in
        # and comes back. `should_match_a_fresh_schema` above already
        # covers the trigger, which rides the same guard and is the half
        # a `CREATE TABLE`-only repair would leave off.
        shaders = Burl::Shaders.new(db.db)
        shaders.create("diamond", "void main() {}")
        shaders.find("diamond").not_nil!.source.should eq("void main() {}")
      ensure
        db.close
      end

      # Forward only, and here that means the file moves 11 -> 13 because
      # 13 genuinely is ahead of it. The step did not run *because* of
      # that; it ran because `shaders` was absent, which is what the next
      # example holds fixed while moving the number the other way.
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "gives a file stamped past 13 its shaders table too, which the number alone would skip (v13)" do
    # The strict case beside the realistic one, in the shape #160
    # established: at 14 the header says "long done" and the schema says
    # otherwise. This is the file the *next* branch cut from here
    # produces, and it is the one a `version < 13` guard would skip in
    # silence -- the same trap one number further along, which is the
    # whole reason the number was removed from the decision rather than
    # merely raised.
    with_wounded_db(FOREIGN_VERSION, ["DROP TABLE shaders"]) do |path|
      db = Burl::Database.open(path)
      begin
        Burl::Shaders.new(db.db).count.should eq(0)
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end

      # Not dragged back to 13: the step ran off the schema, and the
      # number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)

      # And it is idempotent at that number, which is the half a probe
      # buys that a version gate never did.
      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "sets up the no-bindings fixture as a file genuinely missing the table" do
    # The negative half, and this file has been burned by its absence
    # before: without it the two examples below could pass against a
    # fixture that already had `bindings`, which is how a migration spec
    # rots into proving nothing.
    with_wounded_db(25, ["DROP TABLE bindings"]) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'bindings'")
          .as(Int64).should eq(0)
        # The trigger goes with the table -- SQLite drops it -- which is
        # why `#to_v26` can carry both statements under one guard, and
        # is the half a `CREATE TABLE`-only repair would leave off.
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'bindings_set_updated_at'")
          .as(Int64).should eq(0)
      end
      user_version(path).should eq(25)
    end
  end

  it "gives a file already stamped 25 its bindings table (v26)" do
    # 25 is what `CURRENT_VERSION` read on master for every `.burl`
    # opened before this step existed -- the playgrounds, the render
    # fixtures, the author's own notes -- so this is the realistic file
    # rather than an awkward one.
    with_wounded_db(25, ["DROP TABLE bindings"]) do |path|
      db = Burl::Database.open(path)
      begin
        Burl::Bindings.new(db.db).count.should eq(0)
        should_match_a_fresh_schema(db)

        # A working table rather than a shape: a row goes in and comes
        # back, and the trigger that rides the same guard moves
        # `updated_at` on the rebind.
        bindings = Burl::Bindings.new(db.db)
        first, _ = bindings.set("divider", "grain")
        sleep 2.milliseconds
        second, _ = bindings.set("divider", "ink")
        second.shader.should eq("ink")
        second.updated_at.should_not eq(first.updated_at)
      ensure
        db.close
      end

      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "gives a file stamped past 26 its bindings table too, which the number alone would skip (v26)" do
    # ADR-0024's own 2026-09-02 amendment is about exactly this file:
    # it named a schema number that another lineage had already taken,
    # and told whoever built this table to guard the step with a probe
    # rather than with the number. This is that instruction under test.
    with_wounded_db(FOREIGN_VERSION, ["DROP TABLE bindings"]) do |path|
      db = Burl::Database.open(path)
      begin
        Burl::Bindings.new(db.db).count.should eq(0)
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end

      # Not dragged back to 26: the step ran off the schema, and the
      # number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)

      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end
end

# `with_wounded_db` rather than a fixture: the wound is two
# `DROP COLUMN`s and nothing else, so everything else in the file
# stays what the current migration produces and a failure here can
# only be about this step.
#
# **It was one drop until #538, and the second one is not padding.**
# `with_wounded_db` starts from a *current* schema and takes columns
# away, while `ALTER TABLE ADD COLUMN` always appends -- so a wound
# has to remove every column added *after* the one under test, or the
# re-add lands in the wrong place. #538 appended `archived` after
# `view`: dropping `view` alone leaves `archived` behind, `to_v14`
# puts `view` back at the end, and the migrated file carries
# `..., archived, view` where a fresh one carries `..., view,
# archived`. Same columns, same types, different order --
# `should_match_a_fresh_schema` compares DDL text and says so.
#
# That is the guard working rather than being over-strict, and the
# fixture was the thing that was wrong: a file genuinely stamped 13
# has neither column, so a wound leaving one behind was never a v13
# file. Anything appended after `archived` will have to join this
# list for the same reason.
#
# And since v36 (plan 1509) `notes_archived_idx` covers `archived`, and
# SQLite refuses to drop a column an index names, so the index goes first.
# A file stamped 13 has no such index either; the migration's v36 step
# puts it back after the columns, as for any older file.
private NO_VIEW_WOUND = [
  "DROP INDEX notes_archived_idx",
  "ALTER TABLE notes DROP COLUMN view",
  "ALTER TABLE notes DROP COLUMN archived",
  # v39 (ADR-0066) appended `deleted` after `archived`, so it goes too,
  # after the partial index that names it.
  "DROP INDEX notes_deleted_idx",
  "ALTER TABLE notes DROP COLUMN deleted",
]

describe "Burl::Migrate, notes.view (ticket #325)" do
  # 13 -> 14: the column that says which *view* a note opens in. The
  # first step in the file that is a bare `ALTER TABLE ADD COLUMN`
  # rather than a rebuild, and the examples below are about the two
  # things that makes true and the one thing it does not change.

  it "sets up the no-view fixture as a file genuinely missing the column" do
    # The negative half, asserted rather than assumed -- without it every
    # example below could pass against a database that already had the
    # column, which is how a migration spec rots into proving nothing.
    with_wounded_db(13, NO_VIEW_WOUND) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('notes') WHERE name = 'view'")
          .as(Int64).should eq(0)
        # And `archived` too, since #538: the wound claims to make a
        # v13 file and a v13 file has neither column. Asserting only
        # the one this section is named after would let the wound stop
        # removing the other without anything noticing -- which is the
        # failure the constant's comment describes, arriving silently
        # instead of as two red schema comparisons.
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('notes') WHERE name = 'archived'")
          .as(Int64).should eq(0)
      end
      user_version(path).should eq(13)
    end
  end

  it "gives a pre-view file the column and leaves every note alone (v14)" do
    with_wounded_db(13, NO_VIEW_WOUND) do |path|
      before = [] of {String, String}
      with_raw_db(path) do |raw|
        raw.query("SELECT title, updated_at FROM notes ORDER BY id") do |rs|
          rs.each { before << {rs.read(String), rs.read(String)} }
        end
      end
      before.size.should be > 0

      db = Burl::Database.open(path)
      begin
        # The whole schema, not just the column: `ALTER TABLE ADD
        # COLUMN` splices its text into the stored DDL rather than
        # re-deriving it, so "the migrated file matches a fresh one" is
        # a claim about `normalize_sql` as much as about the step, and
        # it is the claim that would fail if either moved.
        should_match_a_fresh_schema(db)

        notes = Burl::Notes.new(db.db)
        # NULL on every existing row, which is the value the column
        # means: a note nobody has switched opens in its format's own
        # rendering.
        notes.all.each { |note| note.view.should be_nil }

        # **And not one `updated_at` moved.** This is the example that
        # makes the design decision testable rather than merely
        # documented: `view` is deliberately outside
        # `notes_set_updated_at`'s `UPDATE OF` list, so adding it cannot
        # report somebody's whole file as modified today. A migration
        # that made every note look edited would be a visible change
        # made by an invisible one.
        after = [] of {String, String}
        with_raw_db(path) do |raw|
          raw.query("SELECT title, updated_at FROM notes ORDER BY id") do |rs|
            rs.each { after << {rs.read(String), rs.read(String)} }
          end
        end
        after.should eq(before)
      ensure
        db.close
      end

      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "gives a file stamped past 14 its view column too, which the number alone would skip (v14)" do
    # #160's shape, one number further along: at 15 the header says
    # "long done" and the schema says otherwise. This is the file the
    # *next* branch cut from here produces, and a `version < 14` guard
    # would skip it in silence.
    with_wounded_db(FOREIGN_VERSION, NO_VIEW_WOUND) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end

      # Not dragged back to 14: the step ran off the schema, and the
      # number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)

      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  it "writes and reads a view through Notes, without touching the tree or updated_at" do
    # The column doing its job, and the two things it deliberately does
    # *not* do. `Notes#set_view` is the one setter in that class that
    # skips `Merkle#touch!`, because `view` is outside
    # `Merkle.serialize_note` -- two files differing only in which view
    # somebody has open are equal notes, and a drain has nothing to
    # reconcile. Both halves are asserted here rather than trusted,
    # since the invariant they are an exception to ("every write through
    # `Notes` touches the tree") is otherwise absolute.
    with_v0_db do |path|
      db = Burl::Database.open(path)
      begin
        notes = Burl::Notes.new(db.db)
        note = notes.all.first
        root_before = notes.merkle.root_hash
        stamp_before = notes.find(note.id).not_nil!.updated_at

        notes.set_view(note.id, "matrix")
        notes.find(note.id).not_nil!.view.should eq("matrix")
        notes.merkle.root_hash.should eq(root_before)
        notes.find(note.id).not_nil!.updated_at.should eq(stamp_before)

        # And the way back, which is what makes it a view rather than a
        # format: `nil` is a real value here and not an absence of one.
        notes.set_view(note.id, nil)
        notes.find(note.id).not_nil!.view.should be_nil
        notes.merkle.root_hash.should eq(root_before)
      ensure
        db.close
      end
    end
  end
end

describe "Burl::Migrate, file_chunks.size_raw (ticket #398)" do
  # 15 -> 16: what a tier-2 chunk inflates to, and the covering index
  # that makes asking cheap. `#to_v15`'s shape -- two statements, two
  # probes -- and `#to_v14`'s cost argument taken much further: a rebuild
  # of `file_chunks` copies every attachment byte in the file, so this
  # step is an `ALTER TABLE ADD COLUMN` and nothing else.
  #
  # The wound drops the index first. SQLite refuses to drop a column an
  # index names, which makes the order load-bearing rather than
  # cosmetic.
  wound = ["DROP INDEX file_chunks_map_idx",
           "ALTER TABLE file_chunks DROP COLUMN size_raw"]

  it "sets up the no-size_raw fixture as a file genuinely missing both" do
    # The negative half, asserted rather than assumed -- without it every
    # example below could pass against a database that already had the
    # column, which is how a migration spec rots into proving nothing.
    with_wounded_db(15, wound) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('file_chunks') WHERE name = 'size_raw'")
          .as(Int64).should eq(0)
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'file_chunks_map_idx'")
          .as(Int64).should eq(0)
        # And it still holds the fixture's chunked attachment, which is
        # what the round trip below is about.
        raw.scalar("SELECT COUNT(*) FROM file_chunks").as(Int64).should eq(2)
      end
      user_version(path).should eq(15)
    end
  end

  it "adds the column and the index, and the pre-v16 chunks still read back (v16)" do
    # The half the brief for #398 insisted on: a file written by the
    # *previous* schema, carried through the migration, still reads. Its
    # rows keep the NULL -- nothing backfills them, because a backfill is
    # an UPDATE and an UPDATE rewrites the megabyte of `data` sitting in
    # each row -- and the bytes come back regardless, because reading
    # them never needed the column.
    with_wounded_db(15, wound) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)

        attachments = Burl::Attachments.new(db.db)
        chunked = attachments.list(4_i64).find! { |a| a.filename == "big.bin" }
        attachments.open_bytes(chunked).should eq(Bytes[1, 2, 3, 4, 5, 6])

        # Untouched, and asserted rather than left implied: this is the
        # one number that says the migration did not rewrite a single
        # chunk row.
        db.db.scalar("SELECT COUNT(*) FROM file_chunks WHERE size_raw IS NULL")
          .as(Int64).should eq(2)
      ensure
        db.close
      end

      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "seeks a pre-v16 stored file anyway, off length(data) (v16)" do
    # The fixture's tier-2 file is `codec = 'stored'`, which is the
    # population a migration cannot help and does not need to: the stored
    # length *is* the original length, so `Attachments#chunk_start?`
    # answers exactly, from rows whose `size_raw` is still NULL.
    with_wounded_db(15, wound) do |path|
      db = Burl::Database.open(path)
      begin
        attachments = Burl::Attachments.new(db.db)
        blob = attachments.chunked_blob_for_hash?("abc123").not_nil!
        blob.codec.should eq("stored")
        # Six bytes in two chunks of three: byte 4 is chunk 1, offset 1.
        attachments.chunk_start?(blob, 4_i64).should eq({1, 3_i64})
      ensure
        db.close
      end
    end
  end

  it "creates the index on a file that has the column and not the index (v16)" do
    # #162's "a step that does several things needs a probe per thing",
    # in the shape that actually happens: a file that met a build between
    # the `ALTER` and the `CREATE INDEX` -- a crash, a full disk, an
    # older build of this branch. One guard over both would read "column
    # exists" and leave that file without the index for good, and the
    # absence is invisible until an attachment is large.
    with_wounded_db(FOREIGN_VERSION, ["DROP INDEX file_chunks_map_idx"]) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('file_chunks') WHERE name = 'size_raw'")
          .as(Int64).should eq(1)
      end

      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end
    end
  end

  it "gives a file stamped past 16 the column too, which the number alone would skip (v16)" do
    # #160's shape, one number further along: the header says "long
    # done" and the schema says otherwise. This is the file the *next*
    # branch cut from here produces, and a `version < 16` guard would
    # skip it in silence.
    with_wounded_db(FOREIGN_VERSION, wound) do |path|
      db = Burl::Database.open(path)
      begin
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end

      # Not dragged back to 16: the step ran off the schema, and the
      # number was never what decided.
      user_version(path).should eq(FOREIGN_VERSION)

      second = Burl::Database.open(path)
      begin
        Burl::Migrate.run(second.db).should be_false
      ensure
        second.close
      end
    end
  end

  # v20 (#60, ADR-0042): `sqlar.content_hash`.
end

describe "Burl::Migrate, sqlar.content_hash (ticket #60)" do
  drop_content_hash = ->(raw : DB::Database) do
    raw.exec "PRAGMA foreign_keys = OFF"
    raw.exec <<-SQL
        CREATE TABLE sqlar_old (
            name       TEXT PRIMARY KEY,
            note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            filename   TEXT NOT NULL,
            mime_type  TEXT,
            mode       INTEGER NOT NULL DEFAULT 33188,
            mtime      INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER)),
            sz         INTEGER NOT NULL,
            data       BLOB NOT NULL,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            CHECK (sz <= 67108864),
            CHECK (name = 'notes/' || note_id || '/' || filename)
        ) STRICT
        SQL
    raw.exec <<-SQL
        INSERT INTO sqlar_old (name, note_id, filename, mime_type, mode, mtime, sz, data, created_at)
        SELECT name, note_id, filename, mime_type, mode, mtime, sz, data, created_at FROM sqlar
        SQL
    raw.exec "DROP TABLE sqlar"
    raw.exec "PRAGMA legacy_alter_table = ON"
    raw.exec "ALTER TABLE sqlar_old RENAME TO sqlar"
    raw.exec "PRAGMA legacy_alter_table = OFF"
    raw.exec "CREATE INDEX sqlar_note_id_idx ON sqlar (note_id)"
    raw.exec "CREATE INDEX sqlar_list_idx ON sqlar (note_id, filename, mime_type, sz, created_at)"
    raw.exec "PRAGMA foreign_keys = ON"
    nil
  end

  it "fills it from the uncompressed bytes, for a deflated row and a stored one" do
    # Both sqlar codecs, because they are different paths through
    # `Attachments.stored_digest` and the stored one is the arm that
    # never inflates. A run of one byte compresses; random-looking
    # bytes do not, so `sz == length(data)` and sqlar's own
    # "equal means stored" convention holds.
    squashy = Bytes.new(4096) { 0x61_u8 }
    lumpy = Random.new(42).random_bytes(4096)

    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Has files", body: "x")
      attachments = Burl::Attachments.new(db.db)
      attachments.add_sqlar(note.id, "squashy.txt", squashy, "text/plain")
      attachments.add_sqlar(note.id, "lumpy.bin", lumpy, "application/octet-stream")
      db.save
      path = db.path
      db.close

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        # The fixture is genuinely both codecs, asserted rather than
        # assumed -- a change to `deflate` that made everything store
        # would leave this example testing one arm twice.
        raw.scalar("SELECT count(*) FROM sqlar WHERE sz = length(data)").as(Int64).should eq(1)
        raw.scalar("SELECT count(*) FROM sqlar WHERE sz <> length(data)").as(Int64).should eq(1)
        drop_content_hash.call(raw)
        raw.scalar("SELECT count(*) FROM pragma_table_info('sqlar') WHERE name = 'content_hash'")
          .as(Int64).should eq(0)
      ensure
        raw.close
      end

      reopened = Burl::Database.open(path)
      begin
        got = {} of String => String
        reopened.db.query("SELECT filename, content_hash FROM sqlar") do |rs|
          rs.each { got[rs.read(String)] = rs.read(String) }
        end
        got["squashy.txt"].should eq(Digest::SHA256.hexdigest(squashy))
        got["lumpy.bin"].should eq(Digest::SHA256.hexdigest(lumpy))
      ensure
        reopened.close
      end
    end
  end

  it "recreates both indexes, the covering one with its column order" do
    # `sqlar_list_idx` is load-bearing rather than tuning -- a `sqlar`
    # row is mostly `data` and SQLite reaches an oversized value
    # through overflow pages, so a query that has to visit the row
    # pays that chain. A rebuild that quietly lost it is a regression
    # no other test names.
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Has files", body: "x")
      Burl::Attachments.new(db.db).add_sqlar(note.id, "a.txt", Bytes.new(64) { 0x61_u8 })
      db.save
      path = db.path
      db.close

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        drop_content_hash.call(raw)
      ensure
        raw.close
      end

      reopened = Burl::Database.open(path)
      begin
        sql = {} of String => String
        reopened.db.query("SELECT name, sql FROM sqlite_master WHERE type = 'index' AND tbl_name = 'sqlar'") do |rs|
          rs.each { sql[rs.read(String)] = rs.read(String?) || "" }
        end
        # `sqlite_`-prefixed names are SQLite's own bookkeeping for the
        # TEXT PRIMARY KEY, not an independent fact about the schema --
        # the same exclusion `SchemaKnowledge` makes, for its reason.
        sql.keys.reject(&.starts_with?("sqlite_")).sort
          # `sqlar_content_hash_idx` joined with v38 (plan 1857: a sticker names its
          # picture by content hash), so a recreated file has three.
          .should eq(["sqlar_content_hash_idx", "sqlar_list_idx", "sqlar_note_id_idx"])
        sql["sqlar_list_idx"].should contain("(note_id, filename, mime_type, sz, created_at)")
      ensure
        reopened.close
      end
    end
  end
end

# ----------------------------------------------------------------- v21
#
# #542. The step is exercised end to end by every other example in this
# file -- `with_test_db` creates a current database and everything under
# it reads binary hashes -- so what is here is the part nothing else
# asks: **the guard's two answers**, and the repair case that is the
# only reason the guard is a seven-table question rather than a
# one-table one.
describe "to_v21" do
  # The **already done** arm, and it is the one the guard could have
  # lost. `#hash_columns_are_binary?` exempts an absent table from the
  # vote ("a table that is absent does not vote"), and an exemption is
  # how a guard quietly stops being able to say yes. A current file has
  # all seven, all binary, and the honest answer is that there is
  # nothing to do.
  it "says already-done on a file it has already converted" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
        db.save
        # Not "Migrate.run returned false" alone -- that is satisfiable
        # by a step that never runs. The columns are the fact.
        %w[objects object_edges note_hashes merkle_roots
          published_copies imports merge_conflicts].each do |table|
          sql = db.db.scalar(
            "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = ?", table).as(String)
          sql.should_not match(/(?:^|\W)(?:hash|parent_hash|child_hash|base_hash|mine_hash|theirs_hash|fork_root|theirs_root|pre_import_root|merged_root|consumed_root)\s+TEXT\b/i)
        end
        Burl::Migrate.run(db.db).should be_false
      ensure
        db.close
      end
    end
  end

  # The **not done** arm, in the shape that is reachable in the wild
  # rather than the one that is not. Nobody can hand this build a
  # genuine pre-21 file *in a spec* -- every database a spec makes is
  # already v21 -- but `#to_v3` can recreate a store table that has gone
  # missing, and before `#hash_type` it recreated it as TEXT beside
  # binary `objects`. That mixture is what the seven-table guard is for:
  # asking `objects` alone calls it converted and leaves the next write
  # to raise "cannot store BLOB value in TEXT column".
  it "converts a file whose store tables disagree with each other" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
        db.save
        db.db.exec "PRAGMA foreign_keys = OFF"
        db.db.exec "DROP TABLE note_hashes"
        db.db.exec <<-SQL
          CREATE TABLE note_hashes (
              note_id INTEGER PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
              hash    TEXT NOT NULL REFERENCES objects(hash)
          ) STRICT
          SQL
        db.db.exec "PRAGMA foreign_keys = ON"

        Burl::Migrate.run(db.db).should be_true

        db.db.scalar("SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'note_hashes'")
          .as(String).should match(/hash\s+BLOB\b/i)
        # And the file works afterwards, which is the half a schema
        # assertion cannot cover: the tree is back and it is consistent.
        db.merkle.consistent?.should be_true
        db.db.scalar("SELECT typeof(hash) FROM note_hashes LIMIT 1").should eq("blob")
      ensure
        db.close
      end
    end
  end
end

# `merge_conflicts.block_set` -- which block set a queued conflict's
# `block_stable_id` names (#525).
#
# `NO_BLOCK_SET_WOUND` is one `DROP COLUMN` because `block_set` is the
# last column added to this table. **Anything appended to
# `merge_conflicts` after it has to join this list**, for
# `NO_VIEW_WOUND`'s reason exactly: a wound starts from a current
# schema and `ALTER TABLE ADD COLUMN` always appends, so a wound that
# leaves a later column behind re-adds this one in the wrong position
# and `should_match_a_fresh_schema` reports the order, correctly.
#
# v31's columns are such later columns, so they go too, and their index
# first, since SQLite will not drop a column an index reads. That is a
# v23 file's table, and `#to_v31` rebuilds it into schema.sql's order.
private NO_BLOCK_SET_WOUND = [
  "DROP INDEX merge_conflicts_one_per_cell",
  "ALTER TABLE merge_conflicts DROP COLUMN undo_root",
  "ALTER TABLE merge_conflicts DROP COLUMN decided_by",
  "ALTER TABLE merge_conflicts DROP COLUMN kind",
  "ALTER TABLE merge_conflicts DROP COLUMN cell",
  "ALTER TABLE merge_conflicts DROP COLUMN block_set",
]

describe "Burl::Migrate, merge_conflicts.block_set (#525)" do
  it "sets up the no-block_set fixture as a file genuinely missing the column" do
    # The negative half, for `notes.view`'s reason: without it every
    # example below could pass against a database that already had the
    # column, which is how a migration spec rots into proving nothing.
    with_wounded_db(23, NO_BLOCK_SET_WOUND) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('merge_conflicts') WHERE name = 'block_set'")
          .as(Int64).should eq(0)
      end
      user_version(path).should eq(23)
    end
  end

  it "gives a pre-column file the column, defaulted to 'body' (v24)" do
    with_wounded_db(23, NO_BLOCK_SET_WOUND) do |path|
      # A row written *before* the column existed, which is the whole
      # population the default is a claim about. It can only have been
      # a body block or a note's scalars: `Import::Pass#insert_conflicts`
      # is the only writer, `#queue` its only gate, and before #525
      # nothing on any of those paths could be about guidance. So
      # `'body'` is not a guess at intent -- it is the only value such a
      # row could have carried.
      with_raw_db(path) do |raw|
        raw.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                 "VALUES ('i1', 'copy', x'00', x'00', x'00')"
        raw.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) " \
                 "VALUES ('i1', 'n1', 'b1', x'00')"
      end

      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT block_set FROM merge_conflicts WHERE block_stable_id = 'b1'")
          .as(String).should eq("body")
        should_match_a_fresh_schema(db)
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end

  it "refuses a block_set the resolver has no arm for" do
    # The CHECK, asserted by its refusal rather than by its presence --
    # a spec that reads the DDL back says the constraint is written
    # down, not that it fires.
    #
    # What it is standing between: `Conflicts.resolve!` dispatches
    # `if scalar? / elsif guidance? / else`, and the `else` is the body
    # arm. So a third value is not rejected there, it is **treated as
    # body** -- which on a row that really is guidance is exactly the
    # pre-#525 behaviour this column removed, `Blocks#note_id_of`
    # raising `no block <id>` past every rescue list in the app and the
    # CLI. The CHECK is what keeps that unreachable, so it has to be
    # shown refusing rather than shown existing.
    with_test_db do |db|
      db.db.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                 "VALUES ('i1', 'copy', x'00', x'00', x'00')"
      expect_raises(SQLite3::Exception, /CHECK constraint failed/) do
        db.db.exec "INSERT INTO merge_conflicts " \
                   "(import_id, note_stable_id, block_stable_id, theirs_hash, block_set) " \
                   "VALUES ('i1', 'n1', 'b1', x'00', 'settings')"
      end
    end
  end
end

# ADR-0016 rule 4 at every bump (#563): an object in a superseded tag is
# dropped on open, and so is anything that names one.
#
# **The fixture is built rather than borrowed, and it carries nobody's
# notes.** #563's crash was diagnosed against Paul's own notebook; what
# reproduces the *shape* is three rows — a note object in a superseded
# tag, a current-tag root that names it, and a `merkle_roots` checkpoint
# pinning that root. That is exactly the state his file was in, minus
# every word of his.
#
# The stale body is a real current note object with its leading tag
# netstring swapped, rather than bytes invented here: a hand-written
# body would stop resembling a note the day the serialisation moves,
# and the thing under test is the *tag*, which is the one part this
# keeps honest by spelling a superseded literal.
private def plant_superseded_object(db : DB::Database) : {String, String}
  body = db.query_one("SELECT body FROM objects WHERE kind = 'note' LIMIT 1", as: String)
  # **The prefix is derived, never spelled** -- `wind_tree_forward`
  # below has always done this and this did not. It read
  # `"16:burl-note-v6,x"`, and `burl-note-v6` is **12** bytes, so the
  # netstring declared a length four too long. It passed because the
  # drop reads the tag through SQL and never parses the object, which
  # is green for a reason the example is not about; a render seed
  # copied the same `16:` and died with `netstring is not terminated`.
  stale = "burl-note-v6"
  stale_body = "#{stale.bytesize}:#{stale}," + body.byte_slice(body.index(',').not_nil! + 1)
  stale_hash = Burl::Merkle.digest(stale_body)

  root = Burl::Merkle::Blob.of("root", Burl::Merkle.serialize_root(1, false), [stale_hash])

  db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    Burl::Merkle.bin(stale_hash), stale_body.bytesize, stale_body
  db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
    Burl::Merkle.bin(root.hash), root.text.bytesize, root.text
  db.exec "INSERT INTO object_edges (parent_hash, child_hash, seq) VALUES (?, ?, 0)",
    Burl::Merkle.bin(root.hash), Burl::Merkle.bin(stale_hash)
  db.exec "INSERT INTO merkle_roots (name, hash, kind, created_at) " \
          "VALUES ('checkpoint:superseded', ?, 'checkpoint', '2026-01-01T00:00:00.000Z')",
    Burl::Merkle.bin(root.hash)

  {stale_hash, root.hash}
end

private def object_count(path : String, hash : String) : Int64
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    raw.scalar("SELECT COUNT(*) FROM objects WHERE hash = ?", Burl::Merkle.bin(hash)).as(Int64)
  ensure
    raw.close
  end
end

describe "superseded objects" do
  it "drops an old-tag object, the root that names it, and that root's pin" do
    with_v0_db do |path|
      Burl::Database.open(path).close

      stale_hash = ""
      root_hash = ""
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        stale_hash, root_hash = plant_superseded_object(raw)
        # The red arm. Without this the example would pass on a tree that
        # never planted anything, which is the one way a drop test can be
        # green for the wrong reason.
        raw.scalar("SELECT COUNT(*) FROM objects WHERE hash = ?",
          Burl::Merkle.bin(stale_hash)).as(Int64).should eq 1
      ensure
        raw.close
      end

      Burl::Database.open(path).close

      object_count(path, stale_hash).should eq 0
      # The upward closure, and the half that matters most: the root is
      # in the CURRENT root tag, so a drop that swept only old-tag
      # objects would leave it behind naming nothing -- turning
      # "is not a burl-note-v7 object" into "no object ..." from the
      # same reader.
      object_count(path, root_hash).should eq 0

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name = 'checkpoint:superseded'")
          .as(Int64).should eq 0
        # And the live tree is untouched. A drop that took the file's
        # own tree with it would satisfy every assertion above.
        raw.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name = 'live'").as(Int64).should eq 1
        raw.scalar("SELECT COUNT(*) FROM notes").as(Int64).should be > 0
      ensure
        raw.close
      end
    end
  end

  # Plan 285 BUG: an open reported history lost that the delete guard
  # kept. The drop's lines are said after its deletes succeed, and an
  # abort says what was kept instead.
  it "announces a drop that happened, after it happened, naming the checkpoint that went" do
    # Predicted: "dropped 2 object(s)" (the stale note and its root), and
    # the checkpoint named; the objects are gone when it is said.
    with_v0_db do |path|
      Burl::Database.open(path).close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      stale_hash = begin
        plant_superseded_object(raw)[0]
      ensure
        raw.close
      end
      said = IO::Memory.new
      Burl::Migrate.notices = said
      begin
        Burl::Database.open(path).close
      ensure
        Burl::Migrate.notices = STDERR
      end
      said.to_s.should contain("burl: dropped 2 object(s) written in a superseded tag")
      said.to_s.should contain("checkpoint 'checkpoint:superseded'")
      said.to_s.should_not contain("kept")
      object_count(path, stale_hash).should eq 0
    end
  end

  it "says what it kept, and nothing about a loss, when the delete guard refuses the drop" do
    # Predicted: a remark object in a tag a NEWER burl writes, reached
    # only from a checkpoint, is doomed by the sweep and protected by the
    # guard (every `annotation` object is). The open raises the guard's
    # sentence; the notice says "kept", never "dropped" or "went with
    # them"; the object and the checkpoint are still in the file.
    with_v0_db do |path|
      Burl::Database.open(path).close
      newer = "burl-annotation-v3"
      body = "#{newer.bytesize}:#{newer},a remark a newer burl wrote"
      hash = Burl::Merkle.digest(body)
      root = Burl::Merkle::Blob.of("root", Burl::Merkle.serialize_root(1, false), [hash])
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'annotation', ?, ?)",
          Burl::Merkle.bin(hash), body.bytesize, body
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
          Burl::Merkle.bin(root.hash), root.text.bytesize, root.text
        raw.exec "INSERT INTO object_edges (parent_hash, child_hash, seq) VALUES (?, ?, 0)",
          Burl::Merkle.bin(root.hash), Burl::Merkle.bin(hash)
        raw.exec "INSERT INTO merkle_roots (name, hash, kind, created_at) " \
                 "VALUES ('checkpoint:newer', ?, 'checkpoint', '2026-01-01T00:00:00.000Z')",
          Burl::Merkle.bin(root.hash)
      ensure
        raw.close
      end
      said = IO::Memory.new
      Burl::Migrate.notices = said
      begin
        expect_raises(Exception, /NEWER burl/) { Burl::Database.open(path).close }
      ensure
        Burl::Migrate.notices = STDERR
      end
      said.to_s.should contain("burl: kept 2 object(s) written in a tag this build does not read")
      said.to_s.should contain("so nothing was dropped")
      said.to_s.should_not contain("dropped 2")
      said.to_s.should_not contain("went with them")
      object_count(path, hash).should eq 1
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.scalar("SELECT COUNT(*) FROM merkle_roots WHERE name = 'checkpoint:newer'").as(Int64).should eq 1
      ensure
        raw.close
      end
    end
  end

  it "leaves a file with nothing superseded in it completely alone" do
    # The no-standing case. Every assertion above is satisfiable by a
    # drop that fires on everything, and this is what says it does not.
    with_v0_db do |path|
      Burl::Database.open(path).close

      before = {} of String => Int64
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        before["objects"] = raw.scalar("SELECT COUNT(*) FROM objects").as(Int64)
        before["edges"] = raw.scalar("SELECT COUNT(*) FROM object_edges").as(Int64)
        before["roots"] = raw.scalar("SELECT COUNT(*) FROM merkle_roots").as(Int64)
      ensure
        raw.close
      end

      Burl::Database.open(path).close

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.scalar("SELECT COUNT(*) FROM objects").as(Int64).should eq before["objects"]
        raw.scalar("SELECT COUNT(*) FROM object_edges").as(Int64).should eq before["edges"]
        raw.scalar("SELECT COUNT(*) FROM merkle_roots").as(Int64).should eq before["roots"]
      ensure
        raw.close
      end
    end
  end
end

# #563's other half: a file written by a build one tag AHEAD of this
# one. Paul's ruling is read-only -- never rewritten, never written to,
# and never reported as corruption.
#
# **A pure tag bump, with no schema change, and that is the point of the
# fixture.** `Merkle::NOTE_TAG`'s own header says a bump carries no
# `user_version` bump; it carries no new table or column either. So the
# schema gate ticket #108 built cannot see this file at all -- every
# object and column is recognised -- and only the tag tells you.
# It plants the newer tag **where the detector looks** -- a v8 twin of
# every note object, with `note_hashes` repointed at it -- and leaves
# `object_edges` and the old objects alone.
#
# A real file from a newer build would of course have the whole tree in
# the new tag. Rewriting the edges here too means re-pointing every
# parent as well as every child, in hash order, and a fixture that gets
# that wrong fails as a foreign-key error that looks like the code
# misbehaving (it did, the first time). `Merkle#live_tree_from_the_future?`
# reads `note_hashes` and the live root, so this is the whole of what it
# is entitled to see -- and the assertions below are about what the
# migration does with that answer, not about tree shape.
private def wind_tree_forward(db : DB::Database) : Nil
  future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
  db.query_all("SELECT hex(hash), body FROM objects WHERE kind = 'note'",
    as: {String, String}).each do |(hex, body)|
    ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
    hash = Burl::Merkle.digest(ahead)
    db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
      Burl::Merkle.bin(hash), ahead.bytesize, ahead
    db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
  end
end

describe "a file from the future" do
  it "is not rewritten on open, and nothing is dropped" do
    with_v0_db do |path|
      Burl::Database.open(path).close

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      before = 0_i64
      begin
        wind_tree_forward(raw)
        before = raw.scalar("SELECT COUNT(*) FROM note_hashes").as(Int64)
        before.should be > 0
      ensure
        raw.close
      end

      Burl::Database.open(path).close

      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        # **The whole ruling, in one assertion.** Before #563 this open
        # rehashed the tree backwards into this build's tag, because
        # `#live_tree_current?` says "not current" for a newer tree
        # exactly as it does for an older one.
        ahead = raw.scalar(<<-SQL).as(Int64)
          SELECT COUNT(*) FROM note_hashes nh JOIN objects o ON o.hash = nh.hash
           WHERE substr(o.body, instr(o.body, ':') + 1,
                        instr(o.body, ',') - instr(o.body, ':') - 1)
                 LIKE 'burl-note-v%'
             AND substr(o.body, instr(o.body, ':') + 1,
                        instr(o.body, ',') - instr(o.body, ':') - 1)
                 <> '#{Burl::Merkle::NOTE_TAG}'
          SQL
        ahead.should eq before
      ensure
        raw.close
      end
    end
  end

  it "refuses a write with NewerFileRefused rather than UnknownSchemaRefused" do
    # The schema gate cannot fire here -- nothing about the schema
    # changed -- so this also asserts that the tag gate is doing the
    # work rather than riding on the other one.
    with_v0_db do |path|
      Burl::Database.open(path).close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        wind_tree_forward(raw)
      ensure
        raw.close
      end

      db = Burl::Database.open(path)
      begin
        Burl::SchemaKnowledge.unknown_objects_for(db.db).should be_empty
        # The create is kept in the write log (WLOG-6); the refusal it
        # stands in for is still the tag gate's.
        kept = expect_raises(Burl::KeptInLog) do
          Burl::Notes.new(db.db).create(nil, "Beta", body: "two")
        end
        kept.refused.class.should eq(Burl::NewerFileRefused)
        kept.refused.message.not_nil!.should match(/NEWER burl/)
      ensure
        db.close
      end
    end
  end

  it "reports a future object as FromTheFuture, not as damage" do
    # The read side. `Merkle::Error` reads as "your file is broken" and
    # sends somebody looking for a backup; the subclass says "your burl
    # is old", which is what is actually true.
    ahead = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
    body = "#{ahead.bytesize}:#{ahead},0:,"
    expect_raises(Burl::Merkle::FromTheFuture, /NEWER burl/) do
      Burl::Merkle.parse_note("f" * 64, body, [] of String)
    end
    # ...and an OLDER tag still reads as the plain error it always did.
    old = "12:burl-note-v2,0:,"
    expect_raises(Burl::Merkle::Error, /is not a #{Burl::Merkle::NOTE_TAG} object/) do
      Burl::Merkle.parse_note("f" * 64, old, [] of String)
    end
  end
end

# v30 (BUG FORGETFK, plan 280): `imports.copy_id` loses its key to
# `published_copies`. The wound puts back the table v29 had, with the key
# spelled as v29's schema.sql spelled it, over a file holding one real
# drain that queued one real conflict. `foreign_keys` is off for the
# wound so the DROP cannot cascade into `merge_conflicts`.
private V29_IMPORTS_WOUND = [
  "PRAGMA foreign_keys = OFF",
  <<-SQL,
    CREATE TABLE imports_old (
        import_id       TEXT PRIMARY KEY,
        source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
        copy_id         TEXT REFERENCES published_copies(copy_id),
        fork_root       BLOB NOT NULL,
        theirs_root     BLOB NOT NULL,
        pre_import_root BLOB NOT NULL,
        merged_root     BLOB,
        started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        finished_at     TEXT
    ) STRICT
    SQL
  # Named columns: since v31 `imports` has two more than v29 did.
  "INSERT INTO imports_old SELECT import_id, source_kind, copy_id, fork_root, theirs_root, " \
  "pre_import_root, merged_root, started_at, finished_at FROM imports",
  "DROP TABLE imports",
  "PRAGMA legacy_alter_table = ON",
  "ALTER TABLE imports_old RENAME TO imports",
  "PRAGMA legacy_alter_table = OFF",
]

private IMPORT_ROWS = "SELECT import_id, source_kind, copy_id, hex(fork_root), hex(theirs_root), " \
                      "hex(pre_import_root), hex(merged_root), started_at, finished_at " \
                      "FROM imports ORDER BY import_id"

private def rows_of(db : DB::Database, sql : String, width : Int32) : Array(Array(String?))
  rows = [] of Array(String?)
  db.query(sql) do |rs|
    rs.each { rows << Array(String?).new(width) { rs.read(String?) } }
  end
  rows
end

# Which tables `table`'s foreign keys point at.
private def keys_of(db : DB::Database, table : String) : Array(String)
  targets = [] of String
  db.query("SELECT \"table\" FROM pragma_foreign_key_list(?)", table) do |rs|
    rs.each { targets << rs.read(String) }
  end
  targets
end

# A home that drained a copy once with one conflict queued, then wounded
# back to v29's `imports` and stamped `version`. Yields the path and the
# copy id.
private def with_v29_drained_home(version : Int32, &)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      sid = Burl::Blocks.new(home.db).of(alpha.id)[1].stable_id
      Burl::Blocks.new(home.db).set_text(sid, "MINE")
      home.save
      copy = Burl::Database.open(copy_path)
      Burl::Blocks.new(copy.db).set_text(sid, "THEIRS")
      copy.save
      copy.close
      home.import_from!(copy_path)
      home.save
      home.close

      with_raw_db(home_path) do |raw|
        V29_IMPORTS_WOUND.each { |sql| raw.exec sql }
        raw.exec "PRAGMA user_version = #{version}"
      end
      yield home_path, copy_id
    end
  end
end

describe "Burl::Migrate, imports.copy_id without its key (v30, BUG FORGETFK)" do
  it "sets up the v29 fixture as a file whose drain blocks forget" do
    # The negative half: the wound really is v29's key, and it really
    # refuses the delete forget makes. Without this every example below
    # could pass on a file that never had the key.
    with_v29_drained_home(29) do |path, copy_id|
      with_raw_db(path) do |raw|
        keys_of(raw, "imports").should eq(["published_copies"])
        raw.scalar("SELECT COUNT(*) FROM imports WHERE copy_id = ?", copy_id).as(Int64).should eq(1)
        raw.scalar("SELECT COUNT(*) FROM merge_conflicts").as(Int64).should eq(1)
      end
      # The whole handle inside: the failed statement raises again when
      # the handle closes.
      expect_raises(SQLite3::Exception, /FOREIGN KEY constraint failed/) do
        with_raw_db(path) do |raw|
          raw.using_connection do |conn|
            conn.exec "PRAGMA foreign_keys = ON"
            conn.exec "DELETE FROM published_copies WHERE copy_id = ?", copy_id
          end
        end
      end
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM published_copies WHERE copy_id = ?", copy_id).as(Int64).should eq(1)
      end
      user_version(path).should eq(29)
    end
  end

  [29, FOREIGN_VERSION].each do |version|
    it "drops the key and keeps every drain and conflict, from a file stamped #{version}" do
      with_v29_drained_home(version) do |path, copy_id|
        imports = conflicts = [] of Array(String?)
        with_raw_db(path) do |raw|
          imports = rows_of(raw, IMPORT_ROWS, 9)
          conflicts = rows_of(raw, "SELECT CAST(id AS TEXT), import_id, block_stable_id FROM merge_conflicts", 3)
        end
        imports.map { |row| row[2] }.should eq([copy_id])

        db = Burl::Database.open(path)
        begin
          # Since v31 `imports` keys itself (`superseded_by`); the key v30
          # removed is the one to `published_copies`.
          keys_of(db.db, "imports").should eq(["imports"])
          keys_of(db.db, "merge_conflicts").should eq(["imports"])
          rows_of(db.db, IMPORT_ROWS, 9).should eq(imports)
          rows_of(db.db, "SELECT CAST(id AS TEXT), import_id, block_stable_id FROM merge_conflicts", 3)
            .should eq(conflicts)
          should_match_a_fresh_schema(db)
          Burl::Migrate.run(db.db).should be_false

          db.forget_copy!(copy_id).should be_true
          db.published_copies.map(&.copy_id).should_not contain(copy_id)
          rows_of(db.db, IMPORT_ROWS, 9).should eq(imports)
        ensure
          db.close
        end
        user_version(path).should eq(version == 29 ? Burl::Migrate::CURRENT_VERSION : FOREIGN_VERSION)
      end
    end
  end

  it "creates a fresh file without the key, and finds nothing to do" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        keys_of(db.db, "imports").should eq(["imports"])
        keys_of(db.db, "merge_conflicts").should eq(["imports"])
        Burl::Migrate.run(db.db).should be_false
      ensure
        db.close
      end
      user_version(path).should eq(Burl::Migrate::CURRENT_VERSION)
    end
  end
end

# v31 (ADR-0054, plan 280 MR-SCHEMA; plan 1009 TABLE-RESOLVE): the wound
# puts back v30's `imports` and `merge_conflicts`, spelled as v30's
# schema.sql spelled them, and drops `senders`, over a file holding one
# real drain that queued one real conflict.
private V30_WOUND = [
  "PRAGMA foreign_keys = OFF",
  "DROP TABLE senders",
  <<-SQL,
    CREATE TABLE imports_old (
        import_id       TEXT PRIMARY KEY,
        source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
        copy_id         TEXT,
        fork_root       BLOB NOT NULL,
        theirs_root     BLOB NOT NULL,
        pre_import_root BLOB NOT NULL,
        merged_root     BLOB,
        started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        finished_at     TEXT
    ) STRICT
    SQL
  "INSERT INTO imports_old SELECT import_id, source_kind, copy_id, fork_root, theirs_root, " \
  "pre_import_root, merged_root, started_at, finished_at FROM imports",
  "DROP TABLE imports",
  <<-SQL,
    CREATE TABLE merge_conflicts_old (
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
        UNIQUE (import_id, block_stable_id)
    ) STRICT
    SQL
  "INSERT INTO merge_conflicts_old SELECT id, import_id, note_stable_id, block_stable_id, base_hash, " \
  "mine_hash, theirs_hash, resolved_at, resolution, created_at, block_set FROM merge_conflicts",
  "DROP TABLE merge_conflicts",
  "PRAGMA legacy_alter_table = ON",
  "ALTER TABLE imports_old RENAME TO imports",
  "ALTER TABLE merge_conflicts_old RENAME TO merge_conflicts",
  "PRAGMA legacy_alter_table = OFF",
]

private V31_CONFLICT_ROWS = "SELECT CAST(id AS TEXT), import_id, note_stable_id, block_stable_id, " \
                            "hex(base_hash), hex(mine_hash), hex(theirs_hash), resolved_at, resolution, " \
                            "created_at, block_set FROM merge_conflicts ORDER BY id"

# A home that drained a copy once with one conflict queued, then wounded
# back to v30's tables and stamped `version`. Yields the path.
private def with_v30_drained_home(version : Int32, &)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      sid = Burl::Blocks.new(home.db).of(alpha.id)[1].stable_id
      Burl::Blocks.new(home.db).set_text(sid, "MINE")
      home.save
      copy = Burl::Database.open(copy_path)
      Burl::Blocks.new(copy.db).set_text(sid, "THEIRS")
      copy.save
      copy.close
      home.import_from!(copy_path)
      home.save
      home.close

      with_raw_db(home_path) do |raw|
        V30_WOUND.each { |sql| raw.exec sql }
        raw.exec "PRAGMA user_version = #{version}"
      end
      yield home_path
    end
  end
end

# One queued row on the first import of `db`, at `cell`, by `INSERT OR
# IGNORE` as `Import#insert_conflicts` writes one. Returns how many rows
# the block now has.
private def queue_on(db : DB::Database, block : String, cell : Int32?) : Int64
  import_id = db.scalar("SELECT import_id FROM imports LIMIT 1").as(String)
  theirs = db.scalar("SELECT theirs_hash FROM merge_conflicts LIMIT 1").as(Bytes)
  db.exec "INSERT OR IGNORE INTO merge_conflicts " \
          "(import_id, note_stable_id, block_stable_id, theirs_hash, cell) VALUES (?, ?, ?, ?, ?)",
    import_id, "note-of-#{block}", block, theirs, cell
  db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE block_stable_id = ?", block).as(Int64)
end

describe "Burl::Migrate, held proposals and the cell (v31, ADR-0054 and TABLE-RESOLVE)" do
  it "sets up the v30 fixture as v30's tables, holding one drain and its conflict" do
    # The negative half: without it every example below could pass on a
    # file the wound never touched.
    with_v30_drained_home(30) do |path|
      with_raw_db(path) do |raw|
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('imports') WHERE name = 'state'").as(Int64).should eq(0)
        raw.scalar("SELECT COUNT(*) FROM pragma_table_info('merge_conflicts') WHERE name = 'cell'").as(Int64).should eq(0)
        raw.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name IN ('senders', 'merge_conflicts_one_per_cell')")
          .as(Int64).should eq(0)
        raw.scalar("SELECT COUNT(*) FROM imports").as(Int64).should eq(1)
        raw.scalar("SELECT COUNT(*) FROM merge_conflicts").as(Int64).should eq(1)
      end
      user_version(path).should eq(30)
    end
  end

  [30, FOREIGN_VERSION].each do |version|
    it "adds the columns and senders and keeps every drain and conflict, from a file stamped #{version}" do
      with_v30_drained_home(version) do |path|
        imports = conflicts = [] of Array(String?)
        with_raw_db(path) do |raw|
          imports = rows_of(raw, IMPORT_ROWS, 9)
          conflicts = rows_of(raw, V31_CONFLICT_ROWS, 11)
        end
        conflicts.size.should eq(1)

        db = Burl::Database.open(path)
        begin
          rows_of(db.db, IMPORT_ROWS, 9).should eq(imports)
          rows_of(db.db, V31_CONFLICT_ROWS, 11).should eq(conflicts)
          # Paul, REVIEW 1070 Q2: a drain with a question waiting becomes
          # an open proposal. The fixture's one conflict is unanswered.
          db.db.query_all("SELECT state FROM imports", as: String?).should eq(["open"])
          db.db.scalar("SELECT COUNT(*) FROM imports WHERE superseded_by IS NOT NULL").as(Int64).should eq(0)
          db.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE cell IS NOT NULL OR kind IS NOT NULL " \
                       "OR decided_by IS NOT NULL OR undo_root IS NOT NULL").as(Int64).should eq(0)
          db.db.scalar("SELECT COUNT(*) FROM senders").as(Int64).should eq(0)
          keys_of(db.db, "merge_conflicts").should eq(["imports"])
          should_match_a_fresh_schema(db)
          Burl::Migrate.run(db.db).should be_false
        ensure
          db.close
        end
        user_version(path).should eq(version == 30 ? Burl::Migrate::CURRENT_VERSION : FOREIGN_VERSION)
      end
    end
  end

  # UNKNOWNSCHEMA's boundary. v1.69.1 refuses every write to a file holding
  # an object its schema.sql does not name, and v31's were the first such
  # objects it met. This build must write to a file it migrated, and refuse
  # one holding a single object past v31's.
  it "writes to a file it migrated to v31, and refuses one holding an object v31 does not have" do
    with_v30_drained_home(30) do |path|
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE name = 'senders'").as(Int64).should eq(1)
        Burl::SchemaKnowledge.unknown_objects_for(db.db).should be_empty
        Burl::Notes.new(db.db).create(nil, "Written at v31")
      ensure
        db.close
      end

      with_raw_db(path) do |raw|
        raw.exec "ALTER TABLE imports ADD COLUMN mystery_column TEXT"
        raw.exec "PRAGMA user_version = #{FOREIGN_VERSION}"
      end
      db = Burl::Database.open(path)
      begin
        Burl::SchemaKnowledge.unknown_objects_for(db.db).should eq(["column imports.mystery_column"])
        # Kept in the write log since WLOG-6, for the same refusal.
        kept = expect_raises(Burl::KeptInLog) do
          Burl::Notes.new(db.db).create(nil, "Written past v31")
        end
        kept.refused.should be_a(Burl::UnknownSchemaRefused)
        kept.refused.message.not_nil!.should match(/mystery_column/)
      ensure
        db.close
      end
    end
  end

  it "queues a whole line once, one cell once, and two cells of one line twice" do
    with_v30_drained_home(30) do |path|
      db = Burl::Database.open(path)
      begin
        queue_on(db.db, "line-a", nil).should eq(1)
        queue_on(db.db, "line-a", nil).should eq(1)
        queue_on(db.db, "line-b", 2).should eq(1)
        queue_on(db.db, "line-b", 2).should eq(1)
        queue_on(db.db, "line-b", 3).should eq(2)
      ensure
        db.close
      end
    end
  end

  it "refuses a policy or the primary mark on a sender that is not trusted, and a second primary" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        db.db.exec "INSERT INTO senders (token, alias) VALUES ('t1', 'a stranger')"
        db.db.scalar("SELECT policy FROM senders WHERE token = 't1'").should eq("guarded")
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) do
          db.db.exec "UPDATE senders SET policy = 'sender_wins' WHERE token = 't1'"
        end
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) do
          db.db.exec "UPDATE senders SET is_primary = 1 WHERE token = 't1'"
        end
        db.db.exec "INSERT INTO senders (token, alias, trusted, policy, is_primary) " \
                   "VALUES ('t2', 'my laptop', 1, 'sender_wins', 1)"
        db.db.exec "INSERT INTO senders (token, alias, trusted, policy) VALUES ('t3', 'my phone', 1, 'primary')"
        expect_raises(SQLite3::Exception, /UNIQUE constraint failed/) do
          db.db.exec "UPDATE senders SET is_primary = 1 WHERE token = 't3'"
        end
        expect_raises(SQLite3::Exception, /CHECK constraint failed/) do
          db.db.exec "UPDATE senders SET policy = 'most_recent' WHERE token = 't2'"
        end
      ensure
        db.close
      end
    end
  end
end

describe "Burl::Migrate, a drain's state (v31; Paul, REVIEW 1070 Q2)" do
  it "makes a drain from before v31 accepted when nothing it queued is waiting" do
    with_v30_drained_home(30) do |path|
      with_raw_db(path) do |raw|
        raw.exec "UPDATE merge_conflicts SET resolved_at = '2026-10-31T00:00:00.000Z', resolution = 'mine'"
      end
      db = Burl::Database.open(path)
      begin
        db.db.query_all("SELECT state FROM imports", as: String?).should eq(["accepted"])
      ensure
        db.close
      end
    end
  end

  # A v1.69.0 build drains into a v31 file (measured, lane-importspec's
  # compat rig) and does not know `state`, so its row lands NULL. The
  # column is already there when this build next opens the file, so the
  # rule has to run outside `#to_v31`'s column probe. A drain that never
  # finished keeps NULL: it is neither open nor accepted.
  it "fills in the state of a finished drain an older build wrote into a v31 file, and leaves an unfinished one NULL" do
    with_v30_drained_home(30) do |path|
      Burl::Database.open(path).close
      with_raw_db(path) do |raw|
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        columns = "source_kind, copy_id, fork_root, theirs_root, pre_import_root"
        raw.exec "INSERT INTO imports (import_id, #{columns}, merged_root, finished_at) " \
                 "SELECT 'older-clean', #{columns}, merged_root, finished_at FROM imports LIMIT 1"
        raw.exec "INSERT INTO imports (import_id, #{columns}, merged_root, finished_at) " \
                 "SELECT 'older-waiting', #{columns}, merged_root, finished_at FROM imports LIMIT 1"
        raw.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) " \
                 "SELECT 'older-waiting', note_stable_id, block_stable_id, theirs_hash FROM merge_conflicts LIMIT 1"
        raw.exec "INSERT INTO imports (import_id, #{columns}) " \
                 "SELECT 'older-unfinished', #{columns} FROM imports LIMIT 1"
        raw.query_all("SELECT IFNULL(state, 'NULL') FROM imports WHERE import_id LIKE 'older-%'", as: String)
          .should eq(["NULL", "NULL", "NULL"])
      end

      db = Burl::Database.open(path)
      begin
        db.db.query_all("SELECT import_id || '=' || IFNULL(state, 'NULL') FROM imports " \
                        "WHERE import_id LIKE 'older-%' ORDER BY import_id", as: String)
          .should eq(["older-clean=accepted", "older-unfinished=NULL", "older-waiting=open"])
        db.db.scalar("SELECT COUNT(*) FROM imports WHERE state = 'open' AND import_id NOT LIKE 'older-%'")
          .as(Int64).should eq(1)
      ensure
        db.close
      end
    end
  end

  it "writes open on a drain that queues a conflict, and accepted on a clean one" do
    # A second copy for the clean drain: a second drain of the same copy
    # would supersede the open proposal instead (MR-HOLD, note 1065).
    with_scratch_path do |home_path|
      with_scratch_path do |clean_path|
        with_scratch_path do |copy_path|
          home = Burl::Database.create(home_path)
          begin
            alpha = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
            home.save
            home.publish_copy_to(copy_path)
            home.publish_copy_to(clean_path)
            sid = Burl::Blocks.new(home.db).of(alpha.id)[1].stable_id
            Burl::Blocks.new(home.db).set_text(sid, "MINE")
            home.save
            copy = Burl::Database.open(copy_path)
            Burl::Blocks.new(copy.db).set_text(sid, "THEIRS")
            copy.save
            copy.close
            home.import_from!(copy_path)
            home.db.query_all("SELECT state FROM imports ORDER BY rowid", as: String?).should eq(["open"])

            copy = Burl::Database.open(clean_path)
            Burl::Notes.new(copy.db).create(nil, "Only on the copy")
            copy.save
            copy.close
            home.import_from!(clean_path)
            home.db.query_all("SELECT state FROM imports ORDER BY rowid", as: String?).should eq(["open", "accepted"])
          ensure
            home.close
          end
        end
      end
    end
  end
end

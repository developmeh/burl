require "spec"
require "file_utils"
require "../src/burl"

# Every spec gets its own throwaway `.burl` file rather than an in-memory
# SQLite connection -- `Burl::Database.create` is what actually applies
# schema.sql (via the raw sqlite3_exec bootstrapping path) and sets the
# per-connection pragmas, so specs exercising that path catch what a bare
# `DB.open("sqlite3::memory:")` would not.
def with_test_db(&)
  path = File.tempname("burl-spec", ".burl")
  db = Burl::Database.create(path)
  begin
    yield db
  ensure
    db.close
    File.delete(path) if File.exists?(path)
  end
end

# The blocks a planted note needs, derived from the note's own stable id
# so two databases plant *the same* blocks.
#
# Since ticket #40 a block's identity is inside the note's content hash,
# which makes "two devices hold the same note" a stronger statement than
# it was: they have to agree on the note's lines, not merely on its text.
# Two devices that have exchanged a note do agree; two that independently
# typed the same words do not, and nothing should paper over the
# difference -- so a spec that wants the first case has to plant it, and a
# `#restore` given no blocks re-splits the body and mints fresh ids, which
# is the honest answer for an import and the wrong one for a peer.
def planted_blocks(note_id : Int64, stable_id : String, body : String) : Array(Burl::Blocks::Block)
  previous : String? = nil
  Burl::Blocks.split(body).map_with_index do |text, i|
    previous = Burl::SortKey.key_between(previous, nil, "planted-device")
    Burl::Blocks::Block.new(
      id: 0_i64, note_id: note_id, ordinal: previous.not_nil!,
      # Derived from the note's whole stable id, not a prefix of it: a
      # spec tree where every leaf's id starts with the same letter is
      # normal, and a prefix would have every leaf's first block claiming
      # the same identity.
      text: text, rich_spans: nil, stable_id: "#{stable_id}-block-#{i}")
  end
end

# A scratch path that does not exist yet, removed afterwards -- what the
# export/copy specs need, since every one of those methods refuses to
# overwrite whatever is already at its destination.
#
# `rm_rf`, not `File.delete`: "Export Markdown..." writes a whole
# directory to its path, and a spec that failed halfway through one would
# otherwise leave a tree behind in `/tmp`.
def with_scratch_path(extension : String = ".burl", &)
  path = File.tempname("burl-spec-scratch", extension)
  FileUtils.rm_rf(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path)
  end
end

# Replays a whole SQL script into a brand-new SQLite file, the way a user
# handed a `.sql` export would (`sqlite3 new.db < export.sql`).
#
# Raw `sqlite3_exec`, for exactly the reason `Database.apply_schema` uses
# it and says so: crystal-db compiles one statement at a time, and both
# `schema.sql` and anything exported from it contain triggers whose
# `BEGIN..END` bodies hold their own `;` -- a split-on-`;` importer would
# tear those in half. This is the spec-side twin of that bootstrapping
# path, deliberately *not* a `Burl` API: importing SQL is not a feature
# burl offers, and a helper here is what keeps the round-trip provable
# without inventing one.
def replay_sql_script(sql : String, into path : String) : Nil
  handle = uninitialized LibSQLite3::SQLite3
  flags = SQLite3::Flag::READWRITE | SQLite3::Flag::CREATE
  code = LibSQLite3.open_v2(path, pointerof(handle), flags, nil)
  raise SQLite3::Exception.new(handle) unless code.zero?

  begin
    err = Pointer(UInt8).null
    code = LibSQLite3.exec(handle, sql, nil, nil, pointerof(err))
    raise SQLite3::Exception.new(handle) unless code.zero?
  ensure
    LibSQLite3.close(handle)
  end
end

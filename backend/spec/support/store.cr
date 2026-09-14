require "../../src/burl"

# The two helpers that both `spec_helper.cr` and the playground harness
# (`spec/playground/`) need, in a file neither of them owns.
#
# The split exists for one reason: `spec_helper.cr` starts with
# `require "spec"`, and Crystal's spec library installs an `at_exit` hook
# that runs a suite. `play.cr` is not a suite -- it is a program somebody
# runs to leave `.burl` files on disk and then open them in burl -- and a
# stray "0 examples, 0 failures" printed as it exits would be the least of
# it, since that hook also decides the process's exit status. So the
# scenarios cannot reach through `spec_helper.cr`, and the choice was
# between copying these two bodies into the harness or moving them
# somewhere both sides can require. Both encode facts that are easy to
# get subtly wrong and expensive to have wrong in only one of two copies.
module Burl::Support
  # Replays a whole SQL script into a brand-new SQLite file, the way a
  # user handed a `.sql` export would (`sqlite3 new.db < export.sql`).
  #
  # Raw `sqlite3_exec`, for exactly the reason `Database.apply_schema` uses
  # it and says so: crystal-db compiles one statement at a time, and both
  # `schema.sql` and anything exported from it contain triggers whose
  # `BEGIN..END` bodies hold their own `;` -- a split-on-`;` importer would
  # tear those in half. This is the spec-side twin of that bootstrapping
  # path, deliberately *not* a `Burl` API: importing SQL is not a feature
  # burl offers, and a helper here is what keeps the round-trip provable
  # without inventing one.
  def self.replay_sql_script(sql : String, into path : String) : Nil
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

  # Every hash the store *names* is a hash the store *has* -- the half of
  # the tree's integrity `Merkle#consistent?` does not answer.
  #
  # `#consistent?` rebuilds the tree from the `notes` and `blocks` rows and
  # compares the result against `note_hashes`. Both sides of that
  # comparison are derived from rows, so a store that has lost the objects
  # those hashes name recomputes to exactly the same values and passes
  # green. What it cannot see is a note object naming block bytes that are
  # gone -- which is precisely what a sync peer is handed, since a peer
  # receives objects and not rows.
  #
  # SQLite polices some of this, and not the useful part: `note_hashes.hash`
  # and `merkle_roots.hash` are `REFERENCES objects(hash)`, and
  # `object_edges.parent_hash` cascades from it -- but `child_hash` carries
  # no constraint at all. The child-ward direction, the one that holds a
  # note object's blocks, is the one nothing enforces.
  #
  # Returns the dangling references rather than a Bool, so a failure names
  # what is missing instead of merely reporting that something is.
  def self.dangling_object_refs(db : Burl::Database) : Array(String)
    dangling = [] of String
    db.db.query(<<-SQL) do |rs|
      -- `lower(hex(...))` rather than the column (#542): a hash is a
      -- 32-byte BLOB now, and `||` against one coerces the raw bytes to
      -- text -- embedded NULs and all -- so a report built by
      -- concatenation would name the right row in an unreadable and
      -- unsearchable way. The comparisons stay on the columns, where
      -- BLOB meets BLOB.
      SELECT 'object_edges.child_hash ' || lower(hex(e.child_hash)) ||
             ' (parent ' || lower(hex(e.parent_hash)) || ' seq ' || e.seq || ')'
        FROM object_edges e
       WHERE e.child_hash NOT IN (SELECT hash FROM objects)
      UNION ALL
      SELECT 'note_hashes.hash ' || lower(hex(h.hash)) || ' (note ' || h.note_id || ')'
        FROM note_hashes h
       WHERE h.hash NOT IN (SELECT hash FROM objects)
      SQL
      rs.each { dangling << rs.read(String) }
    end
    dangling
  end
end

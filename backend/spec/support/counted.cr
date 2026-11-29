require "../../src/burl"

# Counters for the work a write *does*, as opposed to the time it takes
# -- ticket #306, and the reason it is a spec rather than a thirteenth
# benchmark.
#
# ## Why counts and not a clock
#
# `backend/db/` holds twelve `*_bench.cr` files and no check runs any of
# them, so every performance number quoted in a comment in this tree came
# from a run somebody did once. The obvious repair -- assert a
# millisecond threshold -- is the wrong one *here specifically*. Several
# `nix flake check` runs share this machine's store by design (the
# justfile says so), and #233 is the standing scar about a check that
# passed and failed the identical tree because it was load-sensitive:
# ~3-6% failure idle, ~58% with the cores busy. A threshold that fires at
# random, and hardest during a wave, is distrusted within a week and
# ignored after that, which is worse than no check at all.
#
# The claims the benchmarks are actually *arguing* about are not times.
# `blocks.cr` rejected an update strategy because it meant "two UPDATEs
# per line on every save"; `merkle.cr` says a thousand-line note writes a
# thousand `object_edges` rows "every time it is rehashed". Those are
# integers. They are the same integer on any machine at any load, they
# regress loudly, and they never flake. The benchmarks keep the clock and
# keep answering "is this fast enough for a person", which counts cannot;
# what changes is that no *gate* depends on one.
#
# ## Why row images and row counts, and not the alternatives
#
# Three mechanisms were available and two were rejected.
#
# - **A wrapper around the `DB` handle**, counting statements. Every
#   class here is typed on the concrete `DB::Database`, so this is not a
#   decorator somebody can slip in from a spec: it means a shim living in
#   *production* code for the benefit of a test. And the claim the code
#   makes is about rows -- "two UPDATEs per line" is per line, i.e. per
#   row -- so the statement count would be a proxy for something the row
#   count measures directly.
# - **SQLite's `total_changes()`.** Cumulative per *connection*, and a
#   file-backed `Burl::Database` opens an unbounded crystal-db pool
#   (`Database.connect`); only `Database.in_memory` pins it to one. A
#   spec that reads the counter off whichever connection the pool hands
#   back is right by accident today and wrong the first time anything
#   opens a second one. `blocks_perf_bench.cr` rejected it for a second
#   reason worth keeping: it is cumulative over *everything* one call
#   touches, so a note rehash's `object_edges` rows land in the same
#   total as the block rows and the answer stops being "how many blocks
#   did this edit rewrite".
# - **Reading the tables before and after**, which is what this does. It
#   needs no plumbing at all, it is immune to the pool because it asks
#   the database rather than a connection, and for the two questions #306
#   is about it is exact rather than a proxy:
#
#   - `blocks` rows are few and wide enough to hold as a before-image, so
#     an INSERT, an UPDATE and a DELETE are told apart by rowid rather
#     than inferred from a count that an insert-plus-delete would leave
#     unchanged.
#   - `objects` and `object_edges` are append-only and content-addressed.
#     Nothing in a write path deletes from them (`Merkle#gc!` is the only
#     thing that does, and it is not a write path), so a `COUNT(*)` delta
#     *is* the number of objects minted -- including the dedupe, since an
#     object whose bytes are already stored fails `INSERT OR IGNORE` and
#     moves the count by zero.
#
# What no row count can see is named in `counted_work_spec.cr` under "what
# this deliberately does not gate", so the gap is a decision rather than
# an oversight.
module Burl::Support::Counted
  # What a write did to one note's `blocks` rows.
  #
  # `kept` is the count of `stable_id`s present both before and after --
  # block *identity*, which is the thing `#reconcile` exists to preserve
  # and the thing `#replace_all` destroys on every line it rewrites. It is
  # deliberately not derivable from the other three: a row can keep its
  # rowid, be counted as one `updated`, and still have handed out a new
  # identity to every peer and every hash.
  record BlockWrites,
    inserted : Int32,
    updated : Int32,
    deleted : Int32,
    kept : Int32 do
    # Rows the statement(s) actually wrote. An insert and an update count
    # once each, not twice.
    def rows : Int32
      inserted + updated + deleted
    end
  end

  # Runs the block and reports what it did to `note_id`'s rows.
  #
  # The before-image is `{rowid, stable_id, ordinal, text}` rather than a
  # count, because `#replace_all` and `#reconcile` differ precisely in
  # which of those columns they move: a row that keeps its rowid and its
  # ordinal while its `stable_id` changes is a *different block* to every
  # peer, and a count would call it no change at all.
  def self.block_writes(blocks : Burl::Blocks, note_id : Int64, &) : BlockWrites
    before = image(blocks, note_id)
    yield
    after = image(blocks, note_id)

    before_ids = before.map(&.[0]).to_set
    after_ids = after.map(&.[0]).to_set
    before_rows = before.to_set
    BlockWrites.new(
      inserted: after.count { |row| !before_ids.includes?(row[0]) },
      updated: after.count { |row| before_ids.includes?(row[0]) && !before_rows.includes?(row) },
      deleted: before.count { |row| !after_ids.includes?(row[0]) },
      kept: (before.map(&.[1]).to_set & after.map(&.[1]).to_set).size)
  end

  private def self.image(blocks : Burl::Blocks, note_id : Int64)
    blocks.of(note_id).map { |b| {b.id, b.stable_id, b.ordinal, b.text} }
  end

  # What a write added to the content-addressed store: one field per
  # `objects.kind` that `Merkle` mints, plus the `object_edges` rows the
  # new objects' children needed.
  #
  # `edges` is the field #306 is really about. A note object names one
  # block hash per *line*, so a write that stored the whole list paid one
  # edge row per line however small the edit was -- and `merkle.cr` says
  # `object_edges` plus its index is the biggest thing in the file. Since
  # ADR-0063 a version can be stored as a delta, whose rows are split
  # between `object_edges` and `edge_copies`, so `edges` counts the rows
  # of both: what the write stored, not the length of the lists.
  record StoreWrites,
    blocks : Int32,
    notes : Int32,
    roots : Int32,
    edges : Int32 do
    def objects : Int32
      blocks + notes + roots
    end
  end

  def self.store_writes(db : DB::Database, &) : StoreWrites
    before = store_image(db)
    yield
    after = store_image(db)
    StoreWrites.new(
      blocks: (after[0] - before[0]).to_i32,
      notes: (after[1] - before[1]).to_i32,
      roots: (after[2] - before[2]).to_i32,
      edges: (after[3] - before[3]).to_i32)
  end

  # Named kinds rather than a `GROUP BY` read into a hash, so a fourth
  # kind arriving in `Merkle` is a compile error here rather than a
  # silently uncounted object.
  private def self.store_image(db : DB::Database) : {Int64, Int64, Int64, Int64}
    db.query_one(<<-SQL) { |rs| {rs.read(Int64), rs.read(Int64), rs.read(Int64), rs.read(Int64)} }
      SELECT (SELECT COUNT(*) FROM objects WHERE kind = 'block'),
             (SELECT COUNT(*) FROM objects WHERE kind = 'note'),
             (SELECT COUNT(*) FROM objects WHERE kind = 'root'),
             (SELECT COUNT(*) FROM object_edges) + (SELECT COUNT(*) FROM edge_copies)
      SQL
  end

  # The stored size of the object a note currently hashes to. `#set_body`
  # writes one of these on every flush, and it is the number that made
  # `burl.burl` grow 10.6 MB to 18.8 MB in a single session.
  def self.note_object_size(db : DB::Database, merkle : Burl::Merkle, note_id : Int64) : Int64
    hash = merkle.hash_of(note_id) || raise "note #{note_id} has no hash"
    db.scalar("SELECT size FROM objects WHERE hash = :hash", Burl::Merkle.bin(hash)).as(Int64)
  end
end

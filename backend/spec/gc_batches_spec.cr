require "./spec_helper"

# The other writer, as another process: this spec binary run again with
# `BURL_SPEC_GC_WRITER` set to `<mode>:<path>:<arg>`. It opens the
# notebook, writes, saves and exits before the spec runner starts.
# - `line`: sets note "A"'s first line back to `arg` on the same block.
#   A block's identity includes its stable id, so only this makes bytes
#   identical to a version that is garbage: the store keeps that note
#   object's existing row (`INSERT OR IGNORE`) and points a new root at it.
# - `pin`: pins the tree `arg`, an old root, as a fork pin would. Exits 3
#   when the root has already been collected (the pin's foreign key).
# Another process, because #compact!'s flock does not stop one, and that
# is what `Merkle#gc!`'s batches have to survive (burl-coordinator,
# 2026-11-27).
private def gc_writer(arg : String) : NoReturn
  mode, path, text = arg.split(':', 3)
  db = Burl::Database.open(path)
  code = 0
  begin
    case mode
    when "line"
      notes = Burl::Notes.new(db.db)
      note = notes.all.find { |n| n.title == "A" }.not_nil!
      blocks = Burl::Blocks.new(db.db)
      blocks.set_text(blocks.of(note.id).first.stable_id, text)
    when "pin"
      begin
        db.merkle.pin!("fork:gc-spec", text)
      rescue SQLite3::Exception
        code = 3
      end
    end
    db.save
  ensure
    db.close
  end
  LibC._exit(code)
end

if writer = ENV["BURL_SPEC_GC_WRITER"]?
  gc_writer(writer)
end

FIRST_LINE = "version 1 line 0"

# Note "A" of 40 lines, then its first line changed on the same block,
# with every root but the live one dropped: version 1's note object, its
# first block and its roots are garbage, and the other 39 blocks are
# shared with version 2. Answers version 1's note object and root.
private def garbage_v1!(db : Burl::Database) : {String, String}
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "A", body: (0...40).map { |i| "version 1 line #{i}" }.join("\n"))
  db.save
  v1_note = db.db.query_one("SELECT lower(hex(hash)) FROM note_hashes WHERE note_id = ?", note.id, as: String)
  v1_root = db.merkle.root_hash
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note.id).first.stable_id, "changed")
  db.save
  db.db.exec("DELETE FROM merkle_roots WHERE kind IN ('checkpoint', 'history')")
  release_note_log!(db)
  # Version 2 is stored as a delta of version 1, which keeps version 1
  # alive as its base (ADR-0063). Stored in full, it leaves version 1 the
  # garbage these examples collect.
  db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
  {v1_note, v1_root}
end

private def garbage_count(db : Burl::Database) : Int64
  db.db.scalar("#{Burl::Merkle::REACHABLE_CTE} SELECT count(*) FROM objects " \
               "WHERE hash NOT IN (SELECT hash FROM reachable)").as(Int64)
end

private def present?(db : Burl::Database, hash : String) : Bool
  db.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", Burl::Merkle.bin(hash)).as(Int64) == 1
end

# Edges whose child is not in the store. `stats`' dangling references are
# `PRAGMA foreign_key_check`, and `object_edges.child_hash` has no
# foreign key, so this is counted as well.
private def missing_children(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM object_edges e " \
               "WHERE NOT EXISTS (SELECT 1 FROM objects o WHERE o.hash = e.child_hash)").as(Int64)
end

private def run_writer(mode : String, path : String, arg : String) : Int32
  status = Process.run(Process.executable_path.not_nil!,
    env: {"BURL_SPEC_GC_WRITER" => "#{mode}:#{path}:#{arg}"},
    output: Process::Redirect::Inherit, error: Process::Redirect::Inherit)
  status.exit_code
end

describe "Merkle#gc! in batches (plan 247, COMPACTMCP)" do
  it "deletes up to 20,000 rows a batch, an object and its edges each counted" do
    Burl::Merkle::GC_BATCH.should eq(20_000)
  end

  it "deletes exactly the garbage, in batches no larger than asked" do
    with_test_db do |db|
      garbage_v1!(db)
      garbage = garbage_count(db)
      garbage.should be >= 4 # the fixture fired: two roots, a note and a block
      # The first frontier holds both old roots, so a batch of 1 is smaller
      # than what is free to go at once.
      counts = [db.db.scalar("SELECT count(*) FROM objects").as(Int64)]
      db.merkle.gc!(batch: 1, on_batch: ->(_locked : Float64) {
        counts << db.db.scalar("SELECT count(*) FROM objects").as(Int64)
        nil
      }).should eq(garbage)
      counts.each_cons_pair { |a, b| (a - b).should eq(1) }
      counts.size.should eq(garbage + 1)
      garbage_count(db).should eq(0)
      missing_children(db).should eq(0)
      Burl::Stats.of(db).dangling_references.should be_empty
    end
  end

  # The hazard the batches open: between two of them, another process
  # stores bytes identical to garbage, keeps that row, and makes it live.
  it "keeps an object another process brings back to life between two batches" do
    with_test_db do |db|
      v1_note, _ = garbage_v1!(db)
      # The fixture fired: version 1's note object is garbage, and present.
      db.db.scalar("#{Burl::Merkle::REACHABLE_CTE} SELECT count(*) FROM reachable WHERE hash = ?",
        Burl::Merkle.bin(v1_note)).as(Int64).should eq(0)
      present?(db, v1_note).should be_true
      wrote = false
      db.merkle.gc!(batch: 1, on_batch: ->(_locked : Float64) {
        unless wrote
          wrote = true
          present?(db, v1_note).should be_true # still there to be brought back
          run_writer("line", db.path, FIRST_LINE).should eq(0)
        end
        nil
      })
      wrote.should be_true # the fixture fired: the writer ran mid-gc
      present?(db, v1_note).should be_true
      missing_children(db).should eq(0)
      Burl::Stats.of(db).dangling_references.should be_empty
      Burl::Notes.new(db.db).all.find { |n| n.title == "A" }.not_nil!.body.lines.first.should eq(FIRST_LINE)
      db.merkle.stale_notes.should be_empty
    end
  end

  # Parents before children: an old tree another process pins between two
  # batches is either already gone (the pin is refused) or still whole.
  it "never leaves a pinnable tree with a missing object under it" do
    with_test_db do |db|
      _, v1_root = garbage_v1!(db)
      code = nil.as(Int32?)
      db.merkle.gc!(batch: 1, on_batch: ->(_locked : Float64) {
        code ||= run_writer("pin", db.path, v1_root)
        nil
      })
      code.should_not be_nil # the fixture fired
      missing_children(db).should eq(0)
      Burl::Stats.of(db).dangling_references.should be_empty
    end
  end

  it "is refused, deleting nothing, while another connection holds the write lock" do
    with_short_busy_timeout do
      with_test_db do |db|
        garbage_v1!(db)
        garbage = garbage_count(db)
        # Waits out the connection's busy_timeout (5 s) first: the batches
        # run on a pinned connection, which `.with_busy_timeout` does not reach.
        holding_the_write_lock(db.path) do
          expect_raises(Burl::WriteRefused) { db.merkle.gc! }
        end
        garbage_count(db).should eq(garbage)
      end
    end
  end
end

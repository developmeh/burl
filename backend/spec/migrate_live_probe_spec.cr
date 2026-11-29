require "./spec_helper"

# Every open asks `Migrate`'s `#live_tree_current?` whether the live tree
# is in this build's tags. Its walk follows every edge, a delta's base row
# too (ADR-0063), so on a file with list deltas it walked each note's
# older versions and theirs: 81% of a warm burl-mcp start on the perf
# fixture, which failed the v38 batch's startup.warm gate (1394 ms against
# 1200; burl-deltaedges, 2026-11-29). A stale live note is a superseded
# object, so the walk now runs only when the store holds one. Helpers are
# prefixed `mlp_`, since every backend spec shares one binary.

# Runs `Migrate.run` on `db` and answers what it said and how many times
# the live tree was walked.
private def mlp_run(db : Burl::Database) : {Bool, Int32}
  walks = 0
  Burl::Migrate.on_live_walk = -> { walks += 1; nil }
  begin
    {Burl::Migrate.run(db.db), walks}
  ensure
    Burl::Migrate.on_live_walk = nil
  end
end

# A note whose versions are stored as list deltas.
private def mlp_deltas(db : Burl::Database) : Burl::Note
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Alpha", body: (1..60).map { |i| "line #{i}" }.join('\n'))
  notes.create(note.id, "Child", body: "under alpha")
  10.times { |i| notes.append_body(note.id, "more #{i}") }
  db.save
  note
end

describe "Burl::Migrate's live tree probe" do
  # Predicted: no walk, and nothing to migrate.
  it "does not walk the live tree when no object is in a superseded tag" do
    with_test_db do |db|
      mlp_deltas(db)
      # The fixture fired: the store holds deltas.
      db.db.scalar("SELECT count(*) FROM object_edges WHERE seq = -1").as(Int64).should be > 0
      migrated, walks = mlp_run(db)
      migrated.should be_false
      walks.should eq(0)
    end
  end

  # Predicted: one walk, which finds the live tree current, and the drop
  # removes the superseded object.
  it "walks the live tree when the store holds a superseded object, and drops it" do
    with_test_db do |db|
      mlp_deltas(db)
      old = Bytes.new(32, 7_u8)
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', 16, 'burl-note-v5,x,')", old
      notices = IO::Memory.new
      Burl::Migrate.notices = notices
      begin
        migrated, walks = mlp_run(db)
        migrated.should be_true
        walks.should eq(1)
      ensure
        Burl::Migrate.notices = STDERR
      end
      db.db.query_one?("SELECT 1 FROM objects WHERE hash = ?", old, as: Int32).should be_nil
    end
  end

  # Predicted: a live root that reaches no note, beside notes, is not
  # current, and the open rebuilds the tree, which reaches them again.
  it "rebuilds a live tree that reaches no note while the file has notes" do
    with_test_db do |db|
      note = mlp_deltas(db)
      block = db.db.query_one("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1", as: Bytes)
      db.db.exec "UPDATE merkle_roots SET hash = ? WHERE name = ?", block, Burl::Merkle::LIVE_ROOT
      migrated, _ = mlp_run(db)
      migrated.should be_true
      live = db.db.query_one("SELECT hash FROM merkle_roots WHERE name = ?", Burl::Merkle::LIVE_ROOT, as: Bytes)
      live.should_not eq(block)
      db.merkle.note_object_hashes(note.stable_id).should_not be_empty
    end
  end
end

require "./spec_helper"

# A compaction drops an archived note's old versions that nothing names
# (#538). A version stored as a delta (ADR-0063) names its base
# through a `seq = -1` edge, which the reachability every collector uses
# follows, so an archived note whose surviving version is a delta kept
# its whole chain of older versions, named by nothing but that chain.
# `Merkle#gc!` rewrites those deltas as full lists first. Helpers are prefixed `asd_`, since every backend spec shares one
# binary.

# Every object the store's roots and queued conflicts reach through their
# lists as read (`Merkle#edges_of`, which resolves a delta), never through
# a delta's base row.
private def asd_by_content(db : Burl::Database) : Set(String)
  seen = Set(String).new
  queue = db.db.query_all("SELECT hash FROM merkle_roots", as: Bytes).map { |b| Burl::Merkle.hex(b) }
  db.db.query("SELECT base_hash, mine_hash, theirs_hash FROM merge_conflicts WHERE resolved_at IS NULL") do |rs|
    rs.each { 3.times { rs.read(Bytes?).try { |b| queue << Burl::Merkle.hex(b) } } }
  end
  while hash = queue.pop?
    next unless seen.add?(hash)
    queue.concat(db.merkle.edges_of(hash))
  end
  seen
end

describe "An archived note's deltas at compaction (ADR-0063)" do
  # Predicted: a long note edited by appends stores its versions as
  # deltas, and compacting after the archive leaves only versions the roots reach by
  # content, with the archived version reading back whole.
  it "keeps no version of the archived note that only a delta's base names" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Alpha", body: (1..60).map { |i| "line #{i}" }.join('\n'))
      10.times { |i| notes.append_body(note.id, "more #{i}") }
      db.merkle.prune_checkpoints!(0, 0, 0)
      release_note_log!(db)
      live = db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", note.id, as: Bytes)
      # The fixture fired: the note's live version is a delta.
      db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", live).as(Int64).should eq(1)

      Burl::Archive.archive!(notes, note.id)
      db.merkle.gc!

      kept = db.merkle.note_object_hashes(note.stable_id)
      kept.size.should be >= 1
      reached = asd_by_content(db)
      kept.reject { |h| reached.includes?(h) }.should be_empty
      archived = Burl::Merkle.hex(db.db.query_one("SELECT hash FROM note_hashes WHERE note_id = ?", note.id, as: Bytes))
      kept.should contain(archived)
      Burl::EdgeLists.digests_to_itself?(db.db, Burl::Merkle.bin(archived)).should be_true
      notes.find(note.id).not_nil!.body.should contain("more 9")
    end
  end
end

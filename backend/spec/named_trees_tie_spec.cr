require "./spec_helper"

# Plan 281, the drain's base choice: two trees named in one millisecond.
# `created_at` has millisecond precision, so `Merkle#named_trees` breaks a
# tie on rowid, as the order the trees were named in. A save restamps
# `live`, and a re-pin restamps its pin, with an upsert. Before this fix
# the upsert kept the row's old rowid, so `live`, rowid 1 forever, lost
# every tie to a row named before it. A drain's import row and home's next
# save landing in one millisecond then picked the drain's tree as the
# newest, and the base was wrong (attachment_drain_spec's two examples).
#
# Each example ties the two rows by hand, so it does not depend on the
# clock, and deletes every other row (a save also writes a checkpoint and
# history), so only the two rows under test compete.
private def tie!(db : Burl::Database, a : String, b : String) : Nil
  db.db.exec("UPDATE merkle_roots SET created_at = (SELECT created_at FROM merkle_roots WHERE name = ?) WHERE name = ?", a, b)
  db.db.scalar("SELECT COUNT(DISTINCT created_at) FROM merkle_roots WHERE name IN (?, ?)", a, b).as(Int64)
    .should eq(1) # the fixture fired: the two really tie
end

describe "Merkle#named_trees, two trees named in one millisecond" do
  it "puts the tree live was saved to last first, though live's row was made first" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "A", body: "one")
      db.save
      older = db.merkle.root_hash
      db.merkle.pin!("probe:older", older)
      notes.set_body(note.id, "two")
      db.save
      newer = db.merkle.root_hash
      newer.should_not eq(older)
      db.db.exec("DELETE FROM merkle_roots WHERE name NOT IN ('live', 'probe:older')")
      tie!(db, "live", "probe:older")

      db.merkle.named_trees.first.hash.should eq(newer)
    end
  end

  it "puts a re-pinned tree first, though its pin's row was made first" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "A", body: "one")
      db.save
      first = db.merkle.root_hash
      db.merkle.pin!("probe:moved", first)
      notes.set_body(note.id, "two")
      db.save
      second = db.merkle.root_hash
      db.merkle.pin!("probe:other", second)
      notes.set_body(note.id, "three")
      db.save
      third = db.merkle.root_hash
      db.merkle.pin!("probe:moved", third) # the restamp under test
      db.db.exec("DELETE FROM merkle_roots WHERE name NOT IN ('probe:moved', 'probe:other')")
      tie!(db, "probe:moved", "probe:other")

      db.merkle.named_trees.first.hash.should eq(third)
    end
  end
end

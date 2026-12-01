require "./spec_helper"

# REVIEW 2026 item 2 (L2), Paul's answer B: a notebook whose reads raise a
# SQLite error stays open read only. burl-ui marks the pool damaged when
# it meets the first such error; this is the backend half, where every
# write is refused at the chokepoints a held file is refused at.
describe "a notebook marked damaged" do
  it "refuses every write, a save and a compaction with the SQLite message, and still reads" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Kept", "a line")
      db.damaged.should be_nil

      db.damage!("database disk image is malformed")

      db.damaged.should eq("database disk image is malformed")
      refused = expect_raises(Burl::DamagedRefused) { notes.create(nil, "Refused") }
      refused.message.to_s.should contain("database disk image is malformed")
      expect_raises(Burl::DamagedRefused) { notes.rename(note.id, "Renamed") }
      expect_raises(Burl::DamagedRefused) { db.save }
      expect_raises(Burl::DamagedRefused) { db.compact! }
      notes.find(note.id).try(&.title).should eq("Kept")
    end
  end

  # burl-ui ignores a held file's refused write silently, at every place
  # that rescues one. A damaged file's refusal is answered the same way
  # (the frame's caption: "read only, as a held file is") because it is
  # one, so no list of those places has to name it.
  it "is refused as a held file's write is" do
    with_test_db do |db|
      db.damage!("database disk image is malformed")
      expect_raises(Burl::HeldElsewhereRefused) { Burl::Notes.new(db.db).create(nil, "Refused") }
    end
  end

  # Each further read that fails says the same thing (the frame's
  # caption), so the first message stays.
  it "keeps the first message" do
    with_test_db do |db|
      db.damage!("database disk image is malformed")
      db.damage!("file is not a database")
      db.damaged.should eq("database disk image is malformed")
    end
  end

  it "is forgotten when the database closes" do
    path = File.tempname("burl-spec", ".burl")
    db = Burl::Database.create(path)
    begin
      pool = db.db
      db.damage!("database disk image is malformed")
      db.close
      Burl::SchemaKnowledge.damaged(pool).should be_nil
    ensure
      {path, "#{path}-wal", "#{path}-shm"}.each { |f| File.delete(f) if File.exists?(f) }
    end
  end
end

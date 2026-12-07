require "./spec_helper"

# RO-CRASH (plan 2320, measured in WLOG-0, note 2324). A notebook whose
# file cannot be written on disk is open read-only from its open: a write
# and a save are refused the way a held file's are, before SQLite is
# asked, so nothing reaches a caller as a bare "attempt to write a
# readonly database". Helpers are prefixed `rodb_`, since every backend
# spec shares one binary.

# A notebook with one note, saved and closed, then opened again with its
# file at `mode`. The folder stays writable, as it was in WLOG-0.
private def rodb_open(mode : Int32, &)
  with_scratch_path do |path|
    seed = Burl::Database.create(path)
    Burl::Notes.new(seed.db).create(nil, "Alpha", body: "alpha text")
    seed.save
    seed.close
    File.chmod(path, mode)
    db = Burl::Database.open(path)
    begin
      yield db, path
    ensure
      db.close
      File.chmod(path, 0o644)
    end
  end
end

describe "a notebook whose file is read-only on disk (RO-CRASH)" do
  it "takes writes when the file is writable, so the fixture is the file's mode alone" do
    rodb_open(0o644) do |db, _path|
      Burl::Notes.new(db.db).create(nil, "Beta", body: "beta text")
      Burl::Notes.new(db.db).all.size.should eq(2)
    end
  end

  it "refuses a write as a read-only file, saying the file is not writable" do
    rodb_open(0o444) do |db, path|
      before = File.read(path)
      error = expect_raises(Burl::HeldElsewhereRefused) do
        Burl::Notes.new(db.db).create(nil, "Beta", body: "beta text")
      end
      error.message.to_s.should contain("not writable")
      Burl::Notes.new(db.db).all.map(&.title).should eq(["Alpha"])
      File.read(path).should eq(before)
    end
  end

  it "refuses a save and a compaction before either touches the file" do
    rodb_open(0o444) do |db, path|
      before = File.read(path)
      saves, compactions = db.saves_issued, db.compactions_issued
      expect_raises(Burl::HeldElsewhereRefused) { db.save }
      expect_raises(Burl::HeldElsewhereRefused) { db.compact! }
      {db.saves_issued, db.compactions_issued}.should eq({saves, compactions})
      File.read(path).should eq(before)
    end
  end
end

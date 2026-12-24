require "./spec_helper"
require "../src/burl/phone_views"

# Plan 1507, SLICE DROID-BADGE: the number beside each notebook in the
# phone's Notebooks list, read off the copy at a path, by the bell's rule.

private OPEN_ONE   = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n"
private OPEN_TWO   = "#{OPEN_ONE}\n## When? {single}\n\n- [ ] Now\n- [ ] Later\n"
private TICKED     = "## Done? {single}\n\n- [x] Yes\n- [ ] No\n"
private MARK_STALE = "## Gone? {single stale}\n\n- [ ] Yes\n- [ ] No\n"

private def count_of(&) : Int32
  count = -1
  with_test_db do |db|
    yield Burl::Notes.new(db.db), db
    db.save
    count = Burl::PhoneEngine.open_at(db.path)
  end
  count
end

describe "Burl::PhoneEngine.open_at (plan 1507, DROID-BADGE: a notebook's open questions)" do
  it "is 0 with no questions" do
    count_of { |notes, _| notes.create(nil, "Prose", body: "Nothing asked.") }.should eq(0)
  end

  it "counts questions, not the notes that hold them" do
    count_of do |notes, _|
      notes.create(nil, "Two", body: OPEN_TWO)
      notes.create(nil, "One", body: OPEN_ONE)
    end.should eq(3)
  end

  it "leaves out an answered question and a stale one" do
    count_of do |notes, _|
      notes.create(nil, "Mixed", body: "#{OPEN_ONE}\n#{TICKED}\n#{MARK_STALE}")
    end.should eq(1)
  end

  it "leaves out an archived note and a deleted one" do
    count_of do |notes, db|
      notes.create(nil, "Kept", body: OPEN_ONE)
      gone = notes.create(nil, "Archived", body: OPEN_ONE)
      deleted = notes.create(nil, "Deleted", body: OPEN_ONE)
      notes.set_archived(gone.id, true)
      db.db.exec("UPDATE notes SET deleted = 1 WHERE id = ?", deleted.id)
    end.should eq(1)
  end

  it "counts a copy stamped with an older format, and leaves the file as it was" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Asked", body: OPEN_ONE)
      db.db.exec("PRAGMA user_version = 44")
      db.save
      before = File.read(db.path)
      Burl::PhoneEngine.open_at(db.path).should eq(1)
      File.read(db.path).should eq(before)
    end
  end

  it "is 0 for a path with no file, and makes none" do
    with_scratch_path do |path|
      Burl::PhoneEngine.open_at(path).should eq(0)
      File.exists?(path).should be_false
    end
  end

  it "is 0 for a file that is not a notebook" do
    with_scratch_path do |path|
      File.write(path, "not a database at all\n" * 100)
      Burl::PhoneEngine.open_at(path).should eq(0)
    end
  end

  # An app that was killed can leave a `-wal` with no `-shm`. The log is
  # then not read, so the count is the one before those writes.
  it "counts without the last writes beside a -wal that has no -shm" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Saved", body: OPEN_ONE)
      db.save
      notes.create(nil, "Only in the log", body: OPEN_ONE)
      with_scratch_path do |left|
        File.copy(db.path, left)
        File.copy("#{db.path}-wal", "#{left}-wal")
        begin
          Burl::PhoneEngine.open_at(left).should eq(1)
          File.exists?("#{left}-shm").should be_false
        ensure
          File.delete?("#{left}-wal")
        end
      end
    end
  end
end

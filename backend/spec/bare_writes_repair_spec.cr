require "./spec_helper"

# The repair of twin sort keys at open is housekeeping: a file that went
# away or was replaced since the handle took it is left alone, as every
# other file this build may not write is, and the open goes on.

class Burl::Database
  def self.spec_repair_twins(database : Database) : Bool
    repair_sort_twins(database)
  end
end

# Two sibling notes under one sort key, on a handle that stays open.
private def bwr_twins(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "A")
    notes.create(nil, "B")
    db.db.exec "UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = 'A') WHERE title = 'B'"
    db.save
    yield db
  end
end

describe "the repair of twin sort keys" do
  it "leaves a file that was moved away, and does not raise" do
    bwr_twins do |db|
      with_scratch_path do |aside|
        File.rename(db.path, aside)
        begin
          Burl::Database.spec_repair_twins(db).should be_false
        ensure
          File.rename(aside, db.path)
        end
      end
    end
  end

  it "leaves a file that was replaced, and does not raise" do
    bwr_twins do |db|
      with_scratch_path do |other|
        Burl::Database.create(other).close
        File.rename(other, db.path)
        Burl::Database.spec_repair_twins(db).should be_false
      end
    end
  end
end

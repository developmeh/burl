require "./spec_helper"

# The held key names the file SQLite opened, not whatever is at the path
# a moment later (plan 285, A3 on note 632). Each example forces a rename
# into one of the two windows a `stat` of the path left open, and asks
# whether the handle still knows it was replaced.

# `.open` with a rename landing between `.connect` and `#initialize`:
# the window a sync tool's rename would have to hit by chance.
class Burl::Database
  def self.open_with_rename_after_connect(path : String, replacement : String) : Database
    db = connect(path)
    File.rename(replacement, path)
    new(path, db)
  end
end

# A second notebook beside `path`, one note `y-own`, closed.
private def other_notebook(path : String) : String
  other = "#{path}.y"
  y = Burl::Database.create(other)
  Burl::Notes.new(y.db).create(nil, "y-own")
  y.close
  other
end

describe "the held key" do
  it "names the file opened when a rename lands between connect and recording the key" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      db = Burl::Database.open_with_rename_after_connect(path, other_notebook(path))
      begin
        db.replaced?.should be_true
        expect_raises(Burl::ReplacedRefused) { Burl::Notes.new(db.db).create(nil, "x-after") }
      ensure
        db.close
      end
    end
  end

  # A new connection opens the replacement, then the original comes back
  # to the path before the held-key step runs. `WriteAudit.install` with
  # a block sets the step that runs first on every new connection, so the
  # swap goes there. It is armed only after the install, which re-runs
  # every step over the idle connection.
  it "names the file a new connection opened when the path changes back before the check" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        other = other_notebook(path)
        armed = false
        Burl::WriteAudit.install(db.db) do
          if armed && File.exists?("#{path}.x")
            File.rename(path, other)
            File.rename("#{path}.x", path)
          end
        end
        File.rename(path, "#{path}.x")
        File.rename(other, path)
        armed = true
        old_conn = db.db.pool.checkout
        begin
          expect_raises(Burl::ReplacedRefused) { db.db.pool.checkout }
        ensure
          db.db.pool.release(old_conn)
        end
        File.exists?("#{path}.x").should be_false # the swap ran
        db.replaced?.should be_true
        db.holding?.should be_false
      ensure
        db.close
        FileUtils.rm_rf("#{path}.y")
      end
    end
  end
end

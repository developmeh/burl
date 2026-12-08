require "./spec_helper"

# RO-SIDEFILES (plan 2320's backlog, from WLOG-0 case A and RO-CRASH): a
# notebook locked down on disk (`chmod 444`, its folder writable) is opened
# and closed with no `-wal` and no `-shm` left beside it. Measured with
# sqlite3: `mode=ro` alone still makes both, and only `immutable=1` makes
# neither. A file whose `-wal` still holds commits opens as before, so
# those commits are read.

private def rsf_side_files(path : String) : Array(String)
  ["#{path}-wal", "#{path}-shm"].select { |p| File.exists?(p) }.map { |p| File.basename(p) }
end

# A notebook with note "Alpha", closed with its WAL folded in and its side
# files gone, then locked down.
private def rsf_locked(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
    db.save
    db.close
    wal, shm = "#{path}-wal", "#{path}-shm"
    File.delete(wal) if File.exists?(wal) && File.size(wal).zero?
    File.delete(shm) if File.exists?(shm)
    rsf_side_files(path).should be_empty # the fixture fired
    File.chmod(path, 0o444)
    begin
      yield path
    ensure
      File.chmod(path, 0o644)
    end
  end
end

describe "a notebook locked down on disk (RO-SIDEFILES)" do
  it "opens, reads and closes with no side files beside it" do
    rsf_locked do |path|
      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).all.map(&.title).should contain("Alpha")
      ensure
        db.close
      end
      rsf_side_files(path).should be_empty
    end
  end

  it "is read-only as RO-CRASH makes it: unwritable, and a write refused with nothing changed" do
    rsf_locked do |path|
      db = Burl::Database.open(path)
      begin
        Burl::SchemaKnowledge.unwritable?(db.db).should be_true
        expect_raises(Burl::UnwritableRefused) { Burl::Notes.new(db.db).create(nil, "Beta") }
      ensure
        db.close
      end
      rsf_side_files(path).should be_empty
    end
  end

  it "leaves no side files through a read-only reader either" do
    rsf_locked do |path|
      reader = Burl::Database.open_reader(path, read_only: true)
      begin
        Burl::Notes.new(reader.db).all.map(&.title).should contain("Alpha")
      ensure
        reader.close
      end
      rsf_side_files(path).should be_empty
    end
  end

  it "still reads a commit a -wal holds, by opening as before" do
    with_scratch_path do |source|
      with_scratch_path do |path|
        db = Burl::Database.create(source)
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Alpha", body: "one")
        db.save
        # A commit left in the -wal: copied while the writer holds it open.
        notes.create(nil, "In the wal", body: "two")
        File.copy(source, path)
        File.copy("#{source}-wal", "#{path}-wal")
        db.close
        File.size("#{path}-wal").should be > 0 # the fixture fired
        File.chmod(path, 0o444)
        begin
          Burl::Database.locked_down?(path).should be_false
          reader = Burl::Database.open_reader(path, read_only: true)
          begin
            Burl::Notes.new(reader.db).all.map(&.title).should contain("In the wal")
          ensure
            reader.close
          end
        ensure
          File.chmod(path, 0o644)
        end
      end
    end
  end
end

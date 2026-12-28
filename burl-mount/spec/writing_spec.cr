require "file_utils"
require "./spec_helper"
require "../src/burl_mount/writing"

private alias Writing = Burl::Mount::Writing

private def with_place(&)
  root = File.tempname("writing")
  Dir.mkdir(root, 0o700)
  path = File.join(root, "notes.burl")
  begin
    Burl::Database.create(path).close
    yield path, File.join(root, "run")
  ensure
    FileUtils.rm_rf(root)
  end
end

private def stamp(path : String, version : Int) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
    other.exec "PRAGMA user_version = #{version}"
  end
end

# A commit by another process, which this one can only learn of through
# SQLite.
private def from_outside(path : String, sql : String) : Nil
  status = Process.run("sqlite3", [path, ".timeout 5000", sql], error: :inherit)
  raise "sqlite3 failed" unless status.success?
end

describe Burl::Mount::Writing do
  it "shows what it wrote and what another process wrote, and leaves the notebook whole" do
    with_place do |path, run|
      writing = Writing.open(path, run)
      begin
        notes = Burl::Notes.new(writing.database.db)
        note = notes.create(nil, "A", "one")
        writing.notebook.tree.note(note.stable_id).not_nil!.body.should eq "one"
        20.times do |i|
          notes.set_body(note.id, "mine #{i}")
          writing.notebook.tree.note(note.stable_id).not_nil!.body.should eq "mine #{i}"
          from_outside(path, "CREATE TABLE IF NOT EXISTS outside (n); INSERT INTO outside VALUES (#{i})")
          from_outside(path, "UPDATE notes SET body = 'theirs #{i}' WHERE id = #{note.id}")
          writing.notebook.tree.note(note.stable_id).not_nil!.body.should eq "theirs #{i}"
          notes.create(nil, "B#{i}", "more")
        end
        writing.database.db.scalar("PRAGMA integrity_check").should eq "ok"
      ensure
        writing.close
      end
    end
  end

  it "refuses a notebook of another format and changes none of its bytes" do
    with_place do |path, run|
      {Burl::Migrate::CURRENT_VERSION - 1, Burl::Migrate::CURRENT_VERSION + 1}.each do |version|
        stamp(path, version)
        before = File.read(path).to_slice
        expect_raises(Writing::Refused, "format v#{version}") { Writing.open(path, run) }
        File.read(path).to_slice.should eq before
      end
    end
  end

  it "lets one mount at a time write a notebook" do
    with_place do |path, run|
      first = Writing.open(path, run)
      begin
        expect_raises(Writing::Refused, "already") { Writing.open(path, run) }
      ensure
        first.close
      end
      Writing.open(path, run).close
    end
  end

  it "knows when the file it writes is no longer the one at the path" do
    with_place do |path, run|
      writing = Writing.open(path, run)
      begin
        writing.intact?.should be_true
        File.rename(path, "#{path}.moved")
        writing.intact?.should be_false
        File.write(path, "another")
        writing.intact?.should be_false
      ensure
        writing.close
      end
    end
  end
end

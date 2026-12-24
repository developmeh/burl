require "./spec_helper"
require "../src/burl/serve"

# A link carries eight characters of its notebook's id (plan 187, slice
# LINKHOME part 5), so every way burl makes or changes a copy keeps the id.

private def nid(db : Burl::Database) : String
  Burl::Identity::Link.notebook_of(db.db).not_nil!
end

private def nid_of(path : String) : String
  db = Burl::Database.open(path)
  begin
    nid(db)
  ensure
    db.close
  end
end

# A notebook on disk with a note in it, and a directory beside it.
private def with_nid_notebook(&)
  with_scratch_path("") do |dir|
    Dir.mkdir(dir)
    path = File.join(dir, "home.burl")
    db = Burl::Database.create(path)
    begin
      Burl::Notes.new(db.db).create(nil, "Plan", "first")
      yield db, dir, nid(db), path
    ensure
      db.close
    end
  end
end

# The notebook at `path` as it was before format v37 added the id.
private def nid_downgrade!(path : String) : Nil
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    raw.exec "DROP TABLE notebook_identity"
    raw.exec "PRAGMA user_version = 36"
  ensure
    raw.close
  end
end

describe "a notebook's id" do
  it "is kept by a snapshot, with and without attachments" do
    with_nid_notebook do |db, dir, id|
      db.publish_snapshot_to(File.join(dir, "whole.burl"))
      db.publish_stripped_snapshot_to(File.join(dir, "stripped.burl"))
      nid_of(File.join(dir, "whole.burl")).should eq(id)
      nid_of(File.join(dir, "stripped.burl")).should eq(id)
    end
  end

  it "is kept by Save a copy, and by the notebook the copy was saved from" do
    with_nid_notebook do |db, dir, id|
      db.save_copy_to(File.join(dir, "copy.burl"))
      nid_of(File.join(dir, "copy.burl")).should eq(id)
      nid(db).should eq(id)
    end
  end

  it "is kept by compaction, and by closing and opening" do
    with_nid_notebook do |db, _, id, path|
      db.compact!
      nid(db).should eq(id)
      nid_of(path).should eq(id)
    end
  end

  it "is kept by a fork and by importing the fork back" do
    with_nid_notebook do |db, dir, id|
      fork_path = File.join(dir, "fork.burl")
      Burl::Fork.write!(db, db.db.query_one("SELECT id FROM notes WHERE title = 'Plan'", as: Int64), fork_path)
      nid_of(fork_path).should eq(id)
      Burl::Import.apply!(db, fork_path, "notebook-id-spec-device")
      nid(db).should eq(id)
    end
  end

  it "is kept by a pull from a computer that serves it" do
    with_nid_notebook do |db, dir, id|
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, log: nil, host_key: Burl::Serve::HostKey.generate)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        pulled = File.join(dir, "pulled.burl")
        Burl::Serve::Client.fetch(host.base_url, gate.code, pulled)
        nid_of(pulled).should eq(id)
        nid(db).should eq(id)
      ensure
        host.close
      end
    end
  end

  # The known exception: neither copy had an id to keep, so each upgrade
  # makes its own. A link from one is looked for in the other by the note's
  # id, which they share.
  it "differs between two copies made before the format that has one" do
    with_nid_notebook do |db, dir, id|
      one = File.join(dir, "one.burl")
      two = File.join(dir, "two.burl")
      db.publish_snapshot_to(one)
      nid_downgrade!(one)
      File.copy(one, two)
      [nid_of(one), nid_of(two), id].uniq.size.should eq(3)
    end
  end
end

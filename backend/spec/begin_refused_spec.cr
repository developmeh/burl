require "./spec_helper"

# A bare `BEGIN IMMEDIATE` on a connection that is used afterward
# (`WriteTransaction.begin!`; plan 2623, found by slice 5b). When another
# process holds the write lock it must say so as `WriteRefused`, which
# callers take for "try again", and leave no statement active: one left
# active refuses the connection's next COMMIT ("SQL statements in
# progress"), which is how a window failed to close, and holds its later
# reads at one snapshot (#316, #319).

# Runs once between an import's reading of the copy and its merge, where
# another process could take the lock. Nil by default, so no other spec in
# the binary meets it.
module Burl::Import
  class_property brs_prepared : Proc(Nil)? = nil

  private def self.prepare_file(db : Database, source_path : String, from_network : Bool = false,
                                rebuild_record : Bool = false) : Prepared
    prepared = previous_def
    if inside = @@brs_prepared
      @@brs_prepared = nil
      inside.call
    end
    prepared
  end
end

# A notebook, a copy of it that has gained a note, and a second connection
# to take the write lock with.
private def brs_import(&)
  copy_path = File.tempname("burl-spec-begin", ".burl")
  with_short_busy_timeout do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Kept", "a line")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).create(nil, "From the copy", "its text")
        copy.save
      ensure
        copy.close
      end
      DB.open("sqlite3://#{URI.encode_path(home.path)}") do |other|
        other.using_connection { |lock| yield home, copy_path, lock }
      end
    end
  end
ensure
  Burl::Import.brs_prepared = nil
  copy_path.try { |path| File.delete?(path) }
end

# What a statement left active would refuse.
private def brs_commits!(db : Burl::Database) : Nil
  db.db.using_connection do |conn|
    conn.exec "BEGIN"
    conn.exec "COMMIT"
  end
end

private def brs_titles(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map(&.title).select(&.in?("Kept", "From the copy"))
end

describe "a BEGIN IMMEDIATE another process's lock refuses (WriteTransaction.begin!)" do
  # Predicted: before the fix the plain SQLite3::Exception comes out.
  it "says so as the copy's objects are adopted, and the import runs once the lock is free" do
    brs_import do |home, copy_path, lock|
      lock.exec "BEGIN IMMEDIATE"
      expect_raises(Burl::WriteRefused) { home.import_from!(copy_path) }
      lock.exec "ROLLBACK"
      brs_commits!(home)
      brs_titles(home).should eq(["Kept"])
      home.import_from!(copy_path)
      brs_titles(home).should eq(["Kept", "From the copy"])
    end
  end

  it "says so as the merge begins, and the import runs once the lock is free" do
    brs_import do |home, copy_path, lock|
      fired = false
      Burl::Import.brs_prepared = -> { fired = true; lock.exec("BEGIN IMMEDIATE"); nil }
      expect_raises(Burl::WriteRefused) { home.import_from!(copy_path) }
      fired.should be_true
      lock.exec "ROLLBACK"
      brs_commits!(home)
      brs_titles(home).should eq(["Kept"])
      home.import_from!(copy_path)
      brs_titles(home).should eq(["Kept", "From the copy"])
    end
  end

  # A held window's upgrade migrates on the pool it goes on reading
  # through, whether or not the lock was free (`Database.upgrade_held`).
  it "says so as a migration begins, and leaves its connection able to commit, with foreign keys on" do
    with_short_busy_timeout do
      with_test_db do |db|
        DB.open("sqlite3://#{URI.encode_path(db.path)}") do |other|
          other.using_connection do |lock|
            lock.exec "BEGIN IMMEDIATE"
            expect_raises(Burl::WriteRefused) { Burl::Migrate.run(db.db) }
            lock.exec "ROLLBACK"
          end
        end
        brs_commits!(db)
        db.db.scalar("PRAGMA foreign_keys").should eq(1)
      end
    end
  end

  it "passes on an error that is not a held lock as it is" do
    with_test_db do |db|
      db.db.using_connection do |conn|
        conn.exec "BEGIN"
        error = expect_raises(SQLite3::Exception) { Burl::WriteTransaction.begin!(conn) }
        error.should_not be_a(Burl::WriteRefused)
        conn.exec "COMMIT"
      end
    end
  end
end

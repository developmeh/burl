require "./spec_helper"

# Ticket #431 (plan 284): a drain checked that its source was at rest -- an
# empty WAL -- and then copied it later with nothing holding it still. A
# second burl could be mid-`#save` on the source (the checkpoint, truncate
# and tail rewrite that tear a whole-file copy, ADR-0017) or commit into
# its WAL after the check. The check and the copy now run under the
# source's own lock, the one every burl's `#save` takes, and the WAL is
# read again after the copy.

# A copy of home with an edit of its own, closed, beside an open home.
private def with_fork_that_wrote(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).create(nil, "Planted", body: "after the fork")
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path
    end
  end
end

module Burl::Import
  @@spec_grow_wal : String? = nil
  @@spec_writer : Burl::Database? = nil

  def self.spec_grow_wal=(path : String?) : Nil
    @@spec_grow_wal = path
  end

  def self.spec_grew : Bool
    !@@spec_writer.nil?
  end

  def self.spec_release! : Nil
    @@spec_writer.try(&.close)
    @@spec_writer = nil
    @@spec_grow_wal = nil
  end

  private def self.copy_source(source_path : String, scratch : String) : Nil
    previous_def
    if (path = @@spec_grow_wal) && path == source_path && @@spec_writer.nil?
      writer = Burl::Database.open(path)
      Burl::Notes.new(writer.db).create(nil, "Late", body: "landed mid-copy")
      @@spec_writer = writer
    end
  end
end

private def titles(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map(&.title).sort
end

describe "a drain holds its source still while it copies it (#431)" do
  it "waits while another writer holds the source's lock, then drains" do
    with_fork_that_wrote do |home, copy_path|
      drained = false
      failure = nil.as(Exception?)
      File.open(Burl::Database.lock_path_for(copy_path), "a") do |holder|
        # Stand in for a second burl mid-save on the source, on the lock its
        # `#save` takes (concurrency_spec.cr's pattern).
        holder.flock_exclusive
        spawn do
          begin
            home.import_from!(copy_path)
            drained = true
          rescue e
            failure = e
          end
        end
        5.times { sleep 40.milliseconds }
        failure.should be_nil
        # Nothing copied while the lock is held: home has not taken the
        # copy's note. (Finishing is not the predicate -- the drain's last
        # step saves a consumption mark into the source, which waits on
        # this lock even when the copy was taken unguarded.)
        titles(home).should_not contain("Planted")
        drained.should be_false
        holder.flock_unlock
      end
      50.times { break if drained || failure; sleep 40.milliseconds }
      raise failure.not_nil! if failure
      drained.should be_true
      titles(home).should contain("Planted")
    end
  end

  it "refuses a source whose WAL holds commits, and drains nothing" do
    with_fork_that_wrote do |home, copy_path|
      open_copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(open_copy.db).create(nil, "Unsaved", body: "only in the WAL")
        File.size("#{copy_path}-wal").should be > 0 # the fixture fired
        before = titles(home)
        expect_raises(Burl::Import::Refused, /is not at rest \(its WAL is not empty\)/) do
          home.import_from!(copy_path)
        end
        titles(home).should eq(before)
      ensure
        open_copy.close
      end
    end
  end

  # The second read: a commit that lands in the source's WAL while the copy
  # runs leaves a scratch that is consistent and short of it. The spec's
  # `copy_source` (reopened above) commits into the source's WAL right
  # after copying, through a connection it keeps open.
  it "refuses when the source's WAL grows during the copy" do
    with_fork_that_wrote do |home, copy_path|
      Burl::Import.spec_grow_wal = copy_path
      begin
        before = titles(home)
        expect_raises(Burl::Import::Refused, /is not at rest/) do
          home.import_from!(copy_path)
        end
        Burl::Import.spec_grew.should be_true # the fixture fired
        titles(home).should eq(before)
      ensure
        Burl::Import.spec_release!
      end
    end
  end
end

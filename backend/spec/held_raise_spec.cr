require "./spec_helper"

# plan 285's backlog, HELDRAISE. A held pool's upgrade (`Database.upgrade_held`)
# runs `Migrate.run`, and anything that raises inside it must leave the
# pool held and read-only, whatever its class. Before this, only a
# `SQLite3::Exception` re-held the pool: a `Migrate::Error` left it marked
# held with `query_only` off.
#
# The seam is a `previous_def` wrapper around `Migrate.settle_object_store!`,
# a step every migration runs inside its transaction, before its COMMIT,
# so nothing in `src/` carries a hook for this. It is one-shot and nil by
# default, so no other spec in the binary meets it. It used to wrap
# `.check_foreign_keys`, which since plan 281's OPENFAST runs only when
# the migration wrote something, and so never ran here.
module Burl::Migrate
  class_property heldraise_inside : Proc(Nil)? = nil

  private def self.settle_object_store!(span : Burl::OTel::Span,
                                        conn : DB::Connection,
                                        known_tags : Enumerable(String) = Merkle::ALL_TAGS) : Bool
    moved = previous_def
    if inside = @@heldraise_inside
      @@heldraise_inside = nil
      inside.call
    end
    moved
  end
end

# The same seam for the save a migrating upgrade owes, after its COMMIT,
# and a count of the saves that returned, for the control that shows the
# owed save completes when nothing is injected.
class Burl::Database
  class_property heldraise_save : Proc(Nil)? = nil
  class_property heldraise_saves_returned = 0

  def save : Nil
    if inside = @@heldraise_save
      @@heldraise_save = nil
      inside.call
    end
    previous_def
    @@heldraise_saves_returned += 1
  end
end

# A full disk, as SQLite reports one. `WriteRefused`'s constructor is the
# precedent for setting the two fields without a handle.
class HeldRaiseFull < SQLite3::Exception
  def initialize
    @message = "database or disk is full"
    @code = 13
  end
end

private def hr_hold_lock(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

private def hr_cleanup(path : String) : Nil
  {path, "#{path}-wal", "#{path}-shm", "#{path}-journal"}.each { |f| File.delete(f) if File.exists?(f) }
end

# A notebook at a fresh path, opened held under another connection's lock,
# and handed over once the lock is free, before anything probes it.
private def with_freed_hold(&)
  path = File.tempname("burl-spec-held-raise", ".burl")
  begin
    Burl::Database.create(path).close
    held : Burl::Database? = nil
    hr_hold_lock(path) do
      held = Burl::Database.open_or_hold(path)
      held.not_nil!.held?.should be_true
    end
    held = held.not_nil!
    begin
      yield held, path
    ensure
      Burl::Migrate.heldraise_inside = nil
      held.close
    end
  ensure
    hr_cleanup(path)
    hr_cleanup("#{path}.away")
  end
end

# A freed hold whose upgrade will migrate for real: dropping a table the
# ladder builds makes a step find its work missing and do it again
# (`connection_state_spec.cr`'s precedent). The examples assert
# `#migrated_at_open?`, so the save they inject into is the one owed.
private def with_migrating_hold(&)
  path = File.tempname("burl-spec-held-raise-save", ".burl")
  begin
    created = Burl::Database.create(path)
    created.db.exec "DROP TABLE guidance_stops"
    created.close
    held : Burl::Database? = nil
    hr_hold_lock(path) do
      held = Burl::Database.open_or_hold(path)
      held.not_nil!.held?.should be_true
    end
    held = held.not_nil!
    begin
      yield held
    ensure
      Burl::Database.heldraise_save = nil
      held.close
    end
  ensure
    hr_cleanup(path)
  end
end

private def query_only?(database : Burl::Database) : Bool
  database.db.scalar("PRAGMA query_only").as(Int64) == 1
end

describe "a held pool whose upgrade raises (plan 285, HELDRAISE)" do
  it "stays held and read-only when the migration raises something that is not a SQLite error" do
    with_freed_hold do |held, _path|
      fired = false
      Burl::Migrate.heldraise_inside = -> {
        fired = true
        raise Burl::Migrate::Error.new("injected by held_raise_spec")
      }
      expect_raises(Burl::Migrate::Error, "injected by held_raise_spec") do
        held.upgrade_if_free!
      end
      fired.should be_true
      held.held?.should be_true
      query_only?(held).should be_true
    end
  end

  # The race lane-heldmoved's guard only narrows: the notebook is moved
  # after the guard's `stat`, while the migration's transaction is open.
  # Its COMMIT is refused by the commit hook (`replacement.cr`), which
  # SQLite reports as `constraint failed`.
  it "stays held and read-only when its notebook is moved away during the migration" do
    with_freed_hold do |held, path|
      Burl::Migrate.heldraise_inside = -> { File.rename(path, "#{path}.away"); nil }
      expect_raises(SQLite3::Exception, "constraint failed") do
        held.upgrade_if_free!
      end
      held.path_empty?.should be_true
      held.held?.should be_true
      query_only?(held).should be_true
    end
  end

  # burl-p0's R1 on d5858cd0: once the migration has committed, a failure
  # in the save it owes must not hold the pool again. Dropping a table the
  # ladder builds makes a real migration run (`connection_state_spec.cr`'s
  # precedent), and `#migrated_at_open?` shows that it did, so the save
  # this injects into is the one the upgrade owes.
  it "becomes writable when the save a migration owes raises after the commit" do
    with_migrating_hold do |held|
      fired = false
      Burl::Database.heldraise_save = -> { fired = true; raise HeldRaiseFull.new }
      held.upgrade_if_free!.should be_true
      fired.should be_true
      held.migrated_at_open?.should be_true
      held.held?.should be_false
      query_only?(held).should be_false
    end
  end

  # burl-p0's E2 on a44c6871: a raise that is not SQLite's (a `stat` race,
  # the pool) must not escape past `.release!` either, where the window
  # would record a failure to become writable on a pool that already is.
  it "becomes writable when the owed save raises something that is not a SQLite error" do
    with_migrating_hold do |held|
      Burl::Database.heldraise_save = -> { raise Burl::Database::NotFoundError.new("injected by held_raise_spec") }
      held.upgrade_if_free!.should be_true
      held.held?.should be_false
      query_only?(held).should be_false
    end
  end

  # burl-p0's E1 on a44c6871, the control for the two above: with nothing
  # injected, the owed save runs and returns. Without it, a save that
  # failed the same way every time would pass both, because the upgrade
  # swallows the failure.
  it "completes the save a migration owes when nothing raises (the control)" do
    with_migrating_hold do |held|
      before = Burl::Database.heldraise_saves_returned
      held.upgrade_if_free!.should be_true
      held.migrated_at_open?.should be_true
      Burl::Database.heldraise_saves_returned.should eq(before + 1)
    end
  end

  # burl-p0's pass on d5858cd0: `.open_or_hold`'s own first upgrade had
  # no rescue, so a raise there left the held pool open with nobody to
  # close it. `.held_by_this_process?` counts a pool while it has
  # connections, which is what a leaked one keeps.
  it "closes the pool when the upgrade at open raises" do
    path = File.tempname("burl-spec-held-raise-open", ".burl")
    begin
      Burl::Database.create(path).close
      Burl::Migrate.heldraise_inside = -> { raise Burl::Migrate::Error.new("injected at open") }
      expect_raises(Burl::Migrate::Error, "injected at open") do
        Burl::Database.open_or_hold(path)
      end
      Burl::Database.held_by_this_process?(path).should be_false
      # The presence control: an open that succeeds is counted, so the
      # false above is the close and not a question that never answers.
      opened = Burl::Database.open_or_hold(path)
      begin
        Burl::Database.held_by_this_process?(path).should be_true
      ensure
        opened.close
      end
    ensure
      Burl::Migrate.heldraise_inside = nil
      hr_cleanup(path)
    end
  end

  # The control: the same freed hold, with nothing injected, upgrades and
  # turns `query_only` off. Without it, the reads above could be answering
  # for a pool that never left read-only.
  it "upgrades and turns query_only off when nothing raises (the control)" do
    with_freed_hold do |held, _path|
      query_only?(held).should be_true
      held.upgrade_if_free!.should be_true
      held.held?.should be_false
      query_only?(held).should be_false
    end
  end
end

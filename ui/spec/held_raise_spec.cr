require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# plan 285's backlog, HELDRAISE. A held window probes for the lock once
# a frame (`#poll_held_elsewhere!`), and when it is free, upgrades. An
# upgrade that raised anything but `SQLITE_BUSY` raised out of the probe,
# which nothing in the frame rescues, and ended the window.
# lane-heldmoved's guard stops the two known causes before the upgrade
# starts, but a notebook moved during the upgrade still raised.
#
# The raise is injected through `Migrate.settle_object_store!`, a step
# every migration runs inside its transaction, before its COMMIT, by a
# `previous_def` wrapper in this file (`backend/spec/held_raise_spec.cr`
# has its twin). One-shot, and nil by default. It used to wrap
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

class Burl::UI::App
  def hr_poll_held! : Nil
    poll_held_elsewhere!
  end

  # Past the probe's cadence, so the next poll probes again.
  def hr_after_cadence! : Nil
    @elapsed += HELD_PROBE_SECONDS
  end

  def hr_after_seconds!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  def hr_held_repaint_hint? : Bool
    held_repaint_hint?
  end

  # What a reopen does to the held state: `#reset_to!` calls this. The
  # whole `#reset_to!` swaps the database, which this spec does not need.
  def hr_reopen! : Nil
    reset_held_state!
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

# A window on a notebook opened held under another program's lock, handed
# over once the lock is free and before its first probe.
private def with_freed_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      Burl::Notes.new(created.db).create(nil, "Kept", "first line", format: "markdown")
      created.save
      created.close
      db = uninitialized Burl::Database
      hr_hold_lock(path) do
        db = Burl::Database.open_or_hold(path)
        db.held?.should be_true
      end
      begin
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db).spec_without_queue!, db, path
      ensure
        Burl::Migrate.heldraise_inside = nil
        db.close
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

describe "a held window whose upgrade raises (plan 285, HELDRAISE)" do
  it "stays open and held, and keeps the reason, when the migration raises" do
    with_freed_window do |app, db, _path|
      fired = false
      Burl::Migrate.heldraise_inside = -> {
        fired = true
        raise Burl::Migrate::Error.new("injected by held_raise_spec")
      }
      app.hr_poll_held!
      fired.should be_true
      app.held_elsewhere?.should be_true
      db.held?.should be_true
      app.held_upgrade_failure.should eq("injected by held_raise_spec")
    end
  end

  # An empty message is truthy, so `||` alone kept "" and the reason said
  # nothing (burl-p0's pass on d5858cd0).
  it "names the exception's class when its message is empty" do
    with_freed_window do |app, _db, _path|
      Burl::Migrate.heldraise_inside = -> { raise Burl::Migrate::Error.new("") }
      app.hr_poll_held!
      app.held_elsewhere?.should be_true
      app.held_upgrade_failure.should eq("Burl::Migrate::Error")
    end
  end

  # The race lane-heldmoved's guard narrows and cannot close: the move
  # lands after the guard's `stat`, inside the migration's transaction,
  # and the commit hook refuses the COMMIT.
  it "stays open and held when its notebook is moved away during the migration" do
    with_freed_window do |app, db, path|
      Burl::Migrate.heldraise_inside = -> { File.rename(path, "#{path}.away"); nil }
      app.hr_poll_held!
      db.path_empty?.should be_true
      app.held_elsewhere?.should be_true
      app.held_upgrade_failure.should eq("constraint failed")
    end
  end

  # After a failure it stops probing until a reopen (burl-p8's ruling).
  # The raise is one-shot, so a probe that did run would upgrade: the
  # later poll staying held is the window not asking, and the reopen
  # becoming writable is the proof that it would have succeeded.
  it "stops probing after a failure, and probes again after a reopen" do
    with_freed_window do |app, db, _path|
      Burl::Migrate.heldraise_inside = -> { raise Burl::Migrate::Error.new("once") }
      app.hr_poll_held!
      app.held_upgrade_failure.should eq("once")
      app.hr_after_cadence!
      app.hr_poll_held!
      app.held_elsewhere?.should be_true
      app.held_upgrade_failure.should eq("once")
      app.hr_reopen!
      app.held_upgrade_failure.should be_nil
      app.hr_poll_held!
      app.held_elsewhere?.should be_false
      db.held?.should be_false
    end
  end
end

# The footer line (note 866): it replaces `waiting N s` once the upgrade
# has failed, and only then.
describe "the footer of a held window whose upgrade raises (plan 285, HELDRAISE)" do
  it "says the upgrade failed, why, and to reopen, in place of the count" do
    with_freed_window do |app, _db, _path|
      app.footer_save_state.should eq("waiting 0 s")
      Burl::Migrate.heldraise_inside = -> { raise Burl::Migrate::Error.new("database or disk is full") }
      app.hr_poll_held!
      app.footer_save_state.should eq("couldn't become writable - database or disk is full - reopen to edit")
      app.footer_read_only?.should be_true
    end
  end

  it "keeps counting while the upgrade has not failed" do
    with_freed_window do |app, _db, path|
      hr_hold_lock(path) do
        app.hr_poll_held!
        app.hr_after_seconds!(3.0)
        app.held_upgrade_failure.should be_nil
        app.footer_save_state.should eq("waiting 3 s")
      end
    end
  end

  # Nothing draws the count once the line replaces it, so the count's
  # "a new second is due" hint would be true on every frame after.
  it "stops asking for a repaint each second once the line replaces the count" do
    with_freed_window do |app, _db, _path|
      Burl::Migrate.heldraise_inside = -> { raise Burl::Migrate::Error.new("once") }
      app.hr_poll_held!
      app.footer_save_state
      app.hr_after_seconds!(2.0)
      app.hr_held_repaint_hint?.should be_false
    end
  end
end

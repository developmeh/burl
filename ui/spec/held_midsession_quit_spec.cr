require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 657's backlog (2): a notebook that another program locks WHILE
# burl has it open writable exits 1 on Ctrl+Q; one held at launch exits
# 0. `#held_elsewhere?` is no help here: it is the pool's mark from
# `Database.open_or_hold`, set only when the lock was held at the open,
# and stays false for a lock taken later.
#
# The seat measured it on a build before plan 285's note 400 (55e1734e),
# where `#shutdown!`'s keep raised `WriteRefused` after one busy wait.
# Since then the frame loop waits on `#ready_to_quit?`, and this pins
# that, in `ui.cr`'s order with no window: `#ready_to_quit?`, then
# `#shutdown!`, then `#close_database!`.

private def hm_hold_lock(path : String, &)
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

private def hm_window(&)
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
      db = Burl::Database.open_or_hold(path)
      db.held?.should be_false # writable at the open: the lock comes later
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db).spec_without_queue!
      app.action_failure_io = IO::Memory.new
      begin
        yield app, db, path
      ensure
        # Again after the example's own `#close_database!`, which is a
        # no-op, so an example that raised before it still lets go of the
        # file instead of failing the leak guard as well.
        db.close
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def hm_body(path : String) : String
  reader = Burl::Database.open(path)
  begin
    Burl::Notes.new(reader.db).all.find! { |n| n.title == "Kept" }.body
  ensure
    reader.close
  end
end

describe "quitting a notebook another program locked while it was open (plan 657, backlog 2)" do
  # The seat's case: text still in the editor when the lock is taken.
  # The frame loop asks `#ready_to_quit?` until the keep lands (plan
  # 285, note 400), so the quit waits rather than raising, and the text
  # is in the file once the other program lets go.
  it "waits while the lock is held, and quits with the typing in the file once it frees" do
    hm_window do |app, db, path|
      app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == "Kept" }.id)
      app.spec_step("edit-body,type: and typed")
      app.mode.should eq(Burl::UI::App::Mode::EditBody) # unflushed: the keep is what meets the lock
      hm_hold_lock(path) do
        app.held_elsewhere?.should be_false # the case: not held at the open
        app.ready_to_quit?.should be_false
      end
      app.ready_to_quit?.should be_true
      app.shutdown!
      app.close_database!
      hm_body(path).should contain("and typed")
    end
  end

  # What is left after the keep is the derived tail's save, and the lock
  # is still held through it: the checkpoint cannot drain, and the close
  # carries on (`#close_database!`'s `CheckpointBusy` rescue).
  it "closes without raising when the lock is held through the close itself" do
    hm_window do |app, db, path|
      app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == "Kept" }.id)
      app.spec_step("edit-body,type: and typed")
      app.spec_step("escape")
      app.dirty_needs_save?.should be_true # the save the close owes is there to meet the lock
      hm_hold_lock(path) do
        app.held_elsewhere?.should be_false
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
      end
      hm_body(path).should contain("and typed")
    end
  end
end

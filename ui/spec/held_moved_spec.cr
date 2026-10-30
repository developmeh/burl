require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# plan 285's backlog, P1 (lane-heldmoved). A held window probes for the
# lock once a frame (`#poll_held_elsewhere!`). When its notebook had
# been moved away or replaced, the probe found the lock "free" and the
# upgrade wrote to a file the path no longer names. SQLite or the commit
# hook refused that write with an error that is not `SQLITE_BUSY`, so it
# raised out of the probe, which nothing in the frame rescues: the
# window crashed once the other program let go. Measured on 19552c85.
class Burl::UI::App
  def hm_poll_held! : Nil
    poll_held_elsewhere!
  end
end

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

private def hm_journal_delete(path : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |d| d.exec "PRAGMA journal_mode=DELETE" }
end

# A notebook at `path`, opened through the held path under another
# program's lock, with `disturb` run while the lock is still held (a
# move, a replacement, or nothing for the control). The block gets the
# window once the lock is free, before its first probe.
private def with_held_window(delete_mode : Bool, disturb : Proc(String, Nil), &)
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
      hm_journal_delete(path) if delete_mode
      db = uninitialized Burl::Database
      hm_hold_lock(path) do
        db = Burl::Database.open_or_hold(path)
        db.held?.should be_true
        disturb.call(path)
      end
      begin
        yield Burl::UI::App.new(Burl::Notes.new(db.db), db), db, path
      ensure
        db.close
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def hm_move_away(path : String) : Nil
  File.rename(path, "#{path}.away")
end

private def hm_replace(path : String) : Nil
  stranger = "#{path}.stranger"
  Burl::Database.create(stranger).close
  hm_journal_delete(stranger)
  File.rename(stranger, path)
end

describe "a held window whose notebook is gone from its path when the lock frees (plan 285, P1)" do
  it "stays held, and does not raise, when the notebook (in WAL) was moved away" do
    with_held_window(false, ->hm_move_away(String)) do |app, db, _path|
      db.path_empty?.should be_true
      app.hm_poll_held!
      app.held_elsewhere?.should be_true
    end
  end

  it "stays held, and does not raise, when the notebook (rollback journal) was moved away" do
    with_held_window(true, ->hm_move_away(String)) do |app, db, _path|
      db.path_empty?.should be_true
      app.hm_poll_held!
      app.held_elsewhere?.should be_true
    end
  end

  it "stays held, and does not raise, when another file was renamed onto its path" do
    with_held_window(true, ->hm_replace(String)) do |app, db, _path|
      db.path_empty?.should be_false
      app.hm_poll_held!
      app.held_elsewhere?.should be_true
    end
  end

  # The control, and the proof that the poll probes at all: with the
  # notebook still at its path, the same first poll makes it writable.
  # Without this arm, "stays held" above would pass for a poll that never
  # probed.
  it "becomes writable at its first poll when the notebook is still at its path (the control)" do
    with_held_window(true, ->(_path : String) { nil }) do |app, db, _path|
      app.hm_poll_held!
      app.held_elsewhere?.should be_false
      db.held?.should be_false
    end
  end
end

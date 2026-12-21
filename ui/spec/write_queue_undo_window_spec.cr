require "./spec_helper"
require "../src/burl_ui/*"

# Undo and redo never wait (plan 2623 slice 6). Ctrl+Z on a change still
# waiting in the queue takes it back out of the queue, and the tree shows
# it undone at once. Ctrl+Z on a change that landed runs with the frame's
# refuse-at-once timeout, never the connection's 5 s; under the lock its
# steps wait in the queue as one group. An undo the queue cannot hold yet
# is not done, and the footer says so in the shape Paul ruled for every
# change slice 7 has not queued yet (REVIEW 2701, 2026-12-19: "The same
# shape serves every change slice 7 has not queued yet."), through
# `Footer.not_while_held`.

class Burl::UI::App
  # One drain, past the probe's cadence, as `#update` runs it after the
  # held probe.
  def wqun_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    poll_held_elsewhere!
    drain_queue!
  end

  def wqun_drain_all! : Nil
    20.times do
      wqun_probe!
      return unless queue_waiting?
    end
  end

  def wqun_titles : Array(String)
    @tree.items.map(&.title)
  end

  # Probes for `seconds` of the frame clock, as frames under the lock
  # would, landing nothing.
  def wqun_wait!(seconds : Float64) : Nil
    (seconds / HELD_PROBE_SECONDS).ceil.to_i.times { wqun_probe! }
  end
end

private def wqun_hold_lock(path : String, &)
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

# As ui.cr's frame loop runs a gesture: refusing at once on a held lock,
# with its `Burl::Queued` arm.
private def wqun_frame(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# A notebook with notes "Kept" and "Other", and a window's settings and
# recovered folder of its own, opened in a window with its queue. Yields
# the path, the database, the window's notes, the window and both ids.
private def wqun_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      made = Burl::Notes.new(created.db)
      kept = made.create(nil, "Kept", "first line", format: "markdown").id
      other = made.create(nil, "Other", "", format: "markdown").id
      created.save
      created.close
      db = Burl::Database.open_or_hold(path)
      begin
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        yield path, db, notes, app, kept, other
      ensure
        db.close
      end
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def wqun_title(db : Burl::Database, id : Int64) : String
  db.db.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

private def wqun_logged(db : Burl::Database, kind : String) : Int64
  db.db.query_one("SELECT count(*) FROM note_log WHERE kind = ?", kind, as: Int64)
end

describe "undo and redo while another process holds the write lock (plan 2623 slice 6)" do
  # The slice's AC: "with the lock held, a rename then Ctrl+Z leaves the
  # old title, and nothing lands for that rename".
  it "takes a waiting rename back at once, and lands nothing for it" do
    wqun_window do |path, db, notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.wqun_titles.should contain("Groceries")
        wqun_frame(app) { app.spec_step("undo") }
        app.wqun_titles.should contain("Kept")
        app.wqun_titles.should_not contain("Groceries")
        notes.find(kept).not_nil!.title.should eq("Kept")
        app.spec_status.should_not eq(Burl::UI::Footer::NOTHING_TO_UNDO)
      end
      app.wqun_drain_all!
      app.queue_waiting?.should be_false
      wqun_title(db, kept).should eq("Kept")
      wqun_logged(db, "rename").should eq(0)
    end
  end

  it "puts a waiting rename back on redo, and lands it" do
    wqun_window do |path, db, _notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        wqun_frame(app) { app.spec_step("undo") }
        wqun_frame(app) { app.spec_step("redo") }
        app.wqun_titles.should contain("Groceries")
      end
      app.wqun_drain_all!
      wqun_title(db, kept).should eq("Groceries")
      wqun_logged(db, "rename").should eq(1)
    end
  end

  it "takes a waiting new note out of the tree on undo, brings it back on redo, and lands it once" do
    wqun_window do |path, db, notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("create-sibling,rename-commit") }
        app.wqun_titles.should contain("New note")
        wqun_frame(app) { app.spec_step("undo") }
        app.wqun_titles.should_not contain("New note")
        notes.resolve_title("New note").should be_nil
        wqun_frame(app) { app.spec_step("redo") }
        app.wqun_titles.should contain("New note")
      end
      app.wqun_drain_all!
      app.queue_waiting?.should be_false
      db.db.query_one("SELECT count(*) FROM notes WHERE title = 'New note'", as: Int64).should eq(1)
    end
  end

  it "takes a waiting new note back on undo, and lands nothing for it" do
    wqun_window do |path, db, _notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("create-sibling,rename-commit") }
        wqun_frame(app) { app.spec_step("undo") }
      end
      app.wqun_drain_all!
      db.db.query_one("SELECT count(*) FROM notes WHERE title = 'New note'", as: Int64).should eq(0)
    end
  end

  it "takes a waiting move back at once, and lands nothing for it" do
    wqun_window do |path, db, notes, app, kept, other|
      app.spec_select!(other)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("indent") }
        notes.children(kept).map(&.id).should eq([other])
        wqun_frame(app) { app.spec_step("undo") }
        notes.children(kept).should be_empty
        notes.children(nil).map(&.title).should eq(["Kept", "Other"])
      end
      app.wqun_drain_all!
      db.db.query_one("SELECT parent_id FROM notes WHERE id = ?", other, as: Int64?).should be_nil
      wqun_logged(db, "move").should eq(0)
    end
  end

  it "takes a waiting delete back at once, and lands nothing for it" do
    wqun_window do |path, db, notes, app, _kept, other|
      app.spec_select!(other)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("delete") }
        notes.find(other).not_nil!.deleted?.should be_true
        wqun_frame(app) { app.spec_step("undo") }
        found = notes.find(other).not_nil!
        {found.parent_id, found.deleted?}.should eq({nil, false})
      end
      app.wqun_drain_all!
      db.db.query_one("SELECT deleted FROM notes WHERE id = ?", other, as: Int64).should eq(0)
      wqun_logged(db, "delete").should eq(0)
    end
  end

  # The coordinator, 2026-12-21: the mechanism, not a wall clock. The
  # undo's window began under the frame's 0 ms timeout, never
  # `WriteTransaction.waiting`'s 5 s.
  it "never waits to undo a landed rename under the lock: the old title shows at once and waits as one group" do
    wqun_window do |path, db, notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
      wqun_title(db, kept).should eq("Groceries")
      wqun_hold_lock(path) do
        Burl::WriteTransaction.forget_last_scoped_begin!
        wqun_frame(app) { app.spec_step("undo") }
        Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
        notes.find(kept).not_nil!.title.should eq("Kept")
        app.wqun_titles.should contain("Kept")
        lines = Burl::WriteQueue.read(Burl::WriteQueue.path_for(path)).lines
        lines.map(&.kind).should eq(["rename"])
        lines.first.group.should_not be_nil
      end
      app.wqun_drain_all!
      wqun_title(db, kept).should eq("Kept")
    end
  end

  it "undoes a waiting rename that landed before Ctrl+Z as a landed one" do
    wqun_window do |path, db, _notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
      end
      app.wqun_drain_all!
      wqun_title(db, kept).should eq("Groceries")
      wqun_frame(app) { app.spec_step("undo") }
      wqun_title(db, kept).should eq("Kept")
      wqun_frame(app) { app.spec_step("redo") }
      wqun_title(db, kept).should eq("Groceries")
    end
  end

  # Replaces slice 2b's "says nothing to undo right after a change the
  # queue kept" (Q1 on REVIEW 2725, "until slice 6").
  it "takes the waiting change back first, not the landed one under it" do
    wqun_window do |path, db, notes, app, kept, other|
      app.spec_select!(other)
      wqun_frame(app) { app.spec_step("rename,type:Renamed,rename-commit") }
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        wqun_frame(app) { app.spec_step("undo") }
        notes.find(kept).not_nil!.title.should eq("Kept")
        notes.find(other).not_nil!.title.should eq("Renamed")
      end
      app.wqun_drain_all!
      {wqun_title(db, kept), wqun_title(db, other)}.should eq({"Kept", "Renamed"})
      wqun_frame(app) { app.spec_step("undo") }
      wqun_title(db, other).should eq("Other")
    end
  end

  # REVIEW 2701, Paul 2026-12-19: "File not attached: another program is
  # writing this notebook" ... "The same shape serves every change slice
  # 7 has not queued yet." A new note's undo deletes it for good, which
  # the queue has no kind for.
  it "does not undo a change the queue cannot hold yet under the lock, says so, and keeps it to undo later" do
    wqun_window do |path, db, notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_frame(app) { app.spec_step("create-sibling,rename-commit") }
      made = notes.resolve_title("New note").not_nil!
      Burl::WriteQueue.provisional?(made).should be_false
      wqun_hold_lock(path) do
        Burl::WriteTransaction.forget_last_scoped_begin!
        wqun_frame(app) { app.spec_step("undo") }
        Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
        app.spec_status.should eq("Not undone: another program is writing this notebook")
        notes.find(made).should_not be_nil
      end
      app.queue_waiting?.should be_false
      wqun_frame(app) { app.spec_step("undo") }
      db.db.query_one?("SELECT 1 FROM notes WHERE id = ?", made, as: Int64).should be_nil
    end
  end

  # The control for golden `queue-undo-waiting-rename` (burl-coordinator,
  # 2026-12-21): its rules cannot say "nothing is waiting", so this does.
  # Past the count's 2 s, a rename still waiting is counted in the save
  # zone, and the same rename undone is not.
  it "counts a waiting rename in the save zone after 2 s, and nothing once Ctrl+Z took it back" do
    wqun_window do |path, _db, _notes, app, kept, _other|
      app.spec_select!(kept)
      wqun_hold_lock(path) do
        wqun_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.wqun_wait!(3.3)
        app.queue_count_line.not_nil!.should start_with("1 change waiting for ")
        wqun_frame(app) { app.spec_step("undo") }
        app.wqun_wait!(3.3)
        app.queue_count_line.should be_nil
      end
    end
  end
end

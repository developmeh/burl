require "./spec_helper"
require "../src/burl_ui/*"

# The window keeps taking input while another process holds the write
# lock, and catches up when it gets it (ADR-0074, plan 2623 slice 2a).

class Burl::UI::App
  # One drain, past the probe's cadence, as `#update` runs it after the
  # held probe.
  def wq_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    poll_held_elsewhere!
    drain_queue!
  end

  # Probes until nothing waits, as frames would: each lands what fits in
  # its 8 ms budget.
  def wq_drain_all! : Nil
    20.times do
      wq_probe!
      return unless queue_waiting?
    end
  end

  def wq_titles : Array(String)
    @tree.items.map(&.title)
  end

  def wq_flush_body! : Nil
    flush_body!
  end

  def wq_named?(title : String) : Bool
    waiting_note_named?(title)
  end

  def wq_editing? : Bool
    editing_body?
  end
end

private def wq_hold_lock(path : String, &)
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
private def wq_frame(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# A notebook with note "Kept" ("first line"), and a window's settings and
# recovered folder of its own. Yields the path and the note's id.
private def wq_notebook(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    begin
      created = Burl::Database.create(path)
      id = Burl::Notes.new(created.db).create(nil, "Kept", "first line", format: "markdown").id
      created.save
      created.close
      yield path, id
    ensure
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def wq_title(db : Burl::Database, id : Int64) : String
  db.db.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
end

private def wq_body(db : Burl::Database, id : Int64) : String
  db.db.query_one("SELECT body FROM notes WHERE id = ?", id, as: String)
end

describe "the window while another process holds the write lock (ADR-0074, plan 2623 slice 2a)" do
  it "opens editable, shows a rename and typing at once, and lands both when the lock frees" do
    wq_notebook do |path, id|
      db = nil.as(Burl::Database?)
      begin
        app = nil.as(Burl::UI::App?)
        wq_hold_lock(path) do
          opened = Burl::Database.open_or_hold(path)
          db = opened
          opened.held?.should be_true
          window = Burl::UI::App.new(Burl::Notes.new(opened.db), opened)
          app = window
          window.queuing?.should be_true
          window.footer_read_only?.should be_false
          window.spec_select!(id)
          wq_frame(window) { window.spec_step("rename,type:Groceries,rename-commit") }
          window.wq_titles.should contain("Groceries")
          wq_frame(window) { window.spec_step("edit-body,type: and more") }
          wq_frame(window) { window.wq_flush_body! }
          window.queue_waiting?.should be_true
          wq_title(opened, id).should eq("Kept")
          # Under the lock, the drain changes nothing and never waits.
          window.wq_probe!
          wq_title(opened, id).should eq("Kept")
        end
        window = app.not_nil!
        held = db.not_nil!
        window.wq_drain_all!
        window.queue_waiting?.should be_false
        wq_title(held, id).should eq("Groceries")
        wq_body(held, id).should contain("and more")
        File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      ensure
        db.try(&.close)
      end
    end
  end

  it "never waits on the lock in a frame: a drain under another process's lock answers at once" do
    wq_notebook do |path, id|
      db = Burl::Database.open_or_hold(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.spec_select!(id)
        wq_hold_lock(path) do
          wq_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
          app.queue_waiting?.should be_true
          started = Time.instant
          app.wq_probe!
          (Time.instant - started).should be < 1.second
          app.queue_waiting?.should be_true
        end
        app.wq_drain_all!
        wq_title(db, id).should eq("Groceries")
      ensure
        db.close
      end
    end
  end

  it "says a new note that waits is waiting when something names it, and raises nothing" do
    wq_notebook do |path, id|
      db = Burl::Database.open_or_hold(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.spec_select!(id)
        wq_hold_lock(path) do
          wq_frame(app) { app.spec_step("create-sibling") }
          app.queue_waiting?.should be_true
          app.wq_titles.should_not contain("New note")
          app.wq_named?("New note").should be_true
          app.spec_status.should eq(%("New note" is waiting to be added))
          app.wq_named?("Not a note").should be_false
        end
        app.wq_drain_all!
        app.wq_titles.should contain("New note")
      ensure
        db.close
      end
    end
  end

  it "leaves a queue file it cannot add beside the notebook, does not queue, and says why" do
    wq_notebook do |path, id|
      queue_path = Burl::WriteQueue.path_for(path)
      header = Burl::WriteQueue::Header.new(1, "q", "another-notebook", "2026-12-19T15:00:00.000Z", "burl spec")
      File.write(queue_path, header.to_json + "\n")
      db = Burl::Database.open_or_hold(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.queuing?.should be_false
        app.footer_save_state.should eq("n.burl-queue was not added: it was made for another notebook")
        File.read(queue_path).should eq(header.to_json + "\n")
        # Without a queue, a rename under the lock is refused as before.
        app.spec_select!(id)
        wq_hold_lock(path) do
          begin
            Burl::WriteTransaction.with_busy_timeout(0) { app.spec_step("rename,type:Groceries,rename-commit") }
          rescue Burl::WriteRefused
            # As ui.cr's last arm answers it.
          end
          app.queue_waiting?.should be_false
        end
        wq_title(db, id).should eq("Kept")
        File.read(queue_path).should eq(header.to_json + "\n")
      ensure
        db.close
        File.delete?(queue_path)
      end
    end
  end

  # The queued counterparts of the pre-queue specs that now run without a
  # queue (`spec_without_queue!`): autosave_freeze_spec, busy_writes_spec,
  # held_midsession_quit_spec and held_raise_spec.

  it "leaves the editor on Esc under the lock, with the typing in the queue" do
    wq_notebook do |path, id|
      db = Burl::Database.open_or_hold(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.spec_select!(id)
        wq_hold_lock(path) do
          wq_frame(app) { app.spec_step("edit-body,type:typed ,escape") }
          app.wq_editing?.should be_false
          app.queue_waiting?.should be_true
          wq_body(db, id).should eq("first line")
        end
        app.wq_drain_all!
        wq_body(db, id).should contain("typed")
      ensure
        db.close
      end
    end
  end

  it "is ready to quit under the lock, and the queue file keeps the typing for the next open" do
    wq_notebook do |path, id|
      db = Burl::Database.open_or_hold(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.spec_select!(id)
        wq_hold_lock(path) do
          wq_frame(app) { app.spec_step("edit-body,type:typed ") }
          app.ready_to_quit?.should be_true
          File.read(Burl::WriteQueue.path_for(path)).should contain("typed")
          wq_body(db, id).should eq("first line")
        end
      ensure
        db.close
      end
    end
  end

  it "queues a new note and a move under the lock, and lands them in order" do
    wq_notebook do |path, id|
      db = Burl::Database.open_or_hold(path)
      begin
        notes = Burl::Notes.new(db.db)
        other = notes.create(nil, "Other", "", format: "markdown").id
        app = Burl::UI::App.new(notes, db)
        app.spec_select!(id)
        wq_hold_lock(path) do
          wq_frame(app) { app.spec_step("create-sibling") }
          app.spec_select!(other)
          wq_frame(app) { app.spec_step("indent") }
          app.queue_waiting?.should be_true
          notes.children(nil).map(&.title).should eq(["Kept", "Other"])
        end
        app.wq_drain_all!
        app.queue_waiting?.should be_false
        notes.all.map(&.title).should contain("New note")
        notes.find(other).not_nil!.parent_id.should eq(id)
      ensure
        db.close
      end
    end
  end
end

require "./spec_helper"
require "../src/burl_ui/*"

# The window syncs its queue file to disk off the frame (ADR-0074,
# "Written append-only, and synced off the frame"). Before this, nothing
# called `Burl::WriteQueue#sync!`: a change kept in the queue survived a
# crash of burl, being in the page cache, but not a crash of the machine.
# Now a frame that finds something appended since the last sync hands a
# duplicate of the file's descriptor to a job, which runs the `fsync` on
# the jobs context, and closing the notebook syncs it once more, at
# once, before the file is let go of. Helpers are prefixed `wqsy_`, since
# every ui spec shares one binary.

class Burl::UI::App
  # Counts the window's syncs, and runs each as the window would.
  def wqsy_count_syncs(count : Array(Int32)) : Nil
    @queue_fsync = ->(fd : IO::FileDescriptor) do
      count << 1
      Burl::WriteQueue.fsync!(fd)
    end
  end

  # Jobs that start only when the spec says so, so a spec can tell what
  # ran on the frame from what ran off it.
  def wqsy_jobs(launched : Array(Proc(Nil))) : Nil
    @jobs = Burl::UI::Jobs.new(->(body : Proc(Nil)) { launched << body; nil })
  end

  # One frame's worth of the queue, as the frame loop runs it: what
  # finished off the frame is applied, then `#update` drains.
  def wqsy_frame! : Nil
    @jobs.apply_finished
    @elapsed += HELD_PROBE_SECONDS
    drain_queue!
  end
end

private def wqsy_hold_lock(path : String, &)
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

# As ui.cr's frame loop runs a gesture, with its `Burl::Queued` arm.
private def wqsy_gesture(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# A notebook with note Kept, opened writable in a window of its own, with
# its syncs counted and its jobs started by hand. Yields the window, the
# path, the note's id, the syncs and the jobs launched. With
# `app_closes`, the spec closes the notebook through the window
# (`App#close_database!`), and it is not closed a second time here.
private def wqsy_window(app_closes = false, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      kept = notes.create(nil, "Kept", "first line", format: "markdown").id
      app = Burl::UI::App.new(notes, db)
      syncs = [] of Int32
      launched = [] of Proc(Nil)
      app.wqsy_count_syncs(syncs)
      app.wqsy_jobs(launched)
      yield app, path, kept, syncs, launched
    ensure
      db.close unless app_closes
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def wqsy_rename(app : Burl::UI::App, id : Int64, title : String) : Nil
  app.spec_select!(id)
  wqsy_gesture(app) { app.spec_step("rename,type:#{title},rename-commit") }
end

describe "the window syncs its queue file off the frame (ADR-0074)" do
  it "syncs a change kept in the queue on a job, not on the frame, once per run of appends" do
    wqsy_window do |app, path, kept, syncs, launched|
      wqsy_hold_lock(path) do
        wqsy_rename(app, kept, "Groceries")
        app.queue_waiting?.should be_true
        app.wqsy_frame!
        # Handed to a job, and not run on the frame.
        syncs.should be_empty
        launched.size.should eq(1)
        launched.shift.call
        syncs.size.should eq(1)
        # Nothing new appended: no second sync.
        app.wqsy_frame!
        launched.should be_empty
        # The next change is synced in its turn.
        wqsy_rename(app, kept, "Errands")
        app.wqsy_frame!
        launched.size.should eq(1)
        launched.shift.call
        syncs.size.should eq(2)
      end
    end
  end

  it "syncs nothing while nothing waits" do
    wqsy_window do |app, _path, _kept, syncs, launched|
      3.times { app.wqsy_frame! }
      launched.should be_empty
      syncs.should be_empty
    end
  end

  it "syncs the queue file at once when the notebook closes with changes waiting" do
    wqsy_window(app_closes: true) do |app, path, kept, syncs, launched|
      wqsy_hold_lock(path) do
        wqsy_rename(app, kept, "Groceries")
        app.wqsy_frame!
        launched.shift.call
        syncs.size.should eq(1)
        # A change no frame has seen yet.
        wqsy_rename(app, kept, "Errands")
      end
      # Then the window closes. The process is about to exit, so the sync
      # runs now, not on a job, and the file stays for the next open.
      app.close_database!
      launched.should be_empty
      syncs.size.should eq(2)
      File.exists?(Burl::WriteQueue.path_for(path)).should be_true
    end
  end
end

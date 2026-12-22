require "./spec_helper"
require "../src/burl_ui/*"

# An export waits behind the edits before it (plan 2623 slice 5a, ADR-0074
# section 4, frame q2-4), and a close leaves it not run (section 5, frames
# q5-1 and q5-2, Paul's REVIEW 2685: "not run after closing:", until the
# next change or until it is run again).

class Burl::UI::App
  def wqx_step(step : String) : Nil
    run_script(step)
  end

  def wqx_jobs=(jobs : Burl::UI::Jobs) : Nil
    @jobs = jobs
  end

  # One frame's landing budget. Every window here lifts it, so an example
  # about what a landing does holds on a loaded machine, where the rename
  # alone can use up the 8 ms (`wqcw_budget`, s34).
  def wqx_budget(budget : Time::Span) : Nil
    @queue_frame_budget = budget
  end

  # One drain, past the probe's cadence, as `#update` runs it.
  def wqx_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    poll_held_elsewhere!
    drain_queue!
  end
end

# Jobs run when the spec says, so an export is seen waiting, then running.
private class WqxLaunch
  getter pending = [] of Proc(Nil)

  def launcher : Proc(Proc(Nil), Nil)
    ->(body : Proc(Nil)) { @pending << body; nil }
  end

  def run_next : Nil
    @pending.shift.call
  end
end

# The queue file's own sync runs at once: only exports wait for the spec.
private class WqxJobs < Burl::UI::Jobs
  def submit(name : String, &work : -> Proc(Nil)) : Nil
    return work.call.call if name == Burl::UI::App::QUEUE_SYNC_JOB
    super(name, &work)
  end
end

private def wqx_hold_lock(path : String, &)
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
private def wqx_frame(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# A notebook "book.burl" with notes "First" and "Second", and a window on
# it whose jobs run by hand. Yields the window, the launcher, the folder,
# the path and Second's id.
private def wqx_window(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    path = File.join(dir, "book.burl")
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "First", "a line")
      second = notes.create(nil, "Second", "another line").id
      db.save
      app = Burl::UI::App.new(notes, db)
      launch = WqxLaunch.new
      app.wqx_jobs = WqxJobs.new(launch.launcher)
      app.wqx_budget(1.hour)
      yield app, launch, dir, path, second
    ensure
      db.close
      File.delete?(Burl::WriteQueue.path_for(path))
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def wqx_exported(dir : String) : String
  Dir.glob(File.join(dir, "book-markdown", "**", "*.md")).map { |f| File.read(f) + "\n" + File.basename(f) }.join("\n")
end

private def wqx_export_markdown(app : Burl::UI::App) : Nil
  app.wqx_step("export-markdown")
  app.wqx_step("browse-confirm")
end

describe "an export while changes wait for the lock (plan 2623 slice 5a)" do
  it "waits behind the rename before it, and runs once the rename has landed" do
    wqx_window do |app, launch, dir, path, second|
      app.spec_select!(second)
      wqx_hold_lock(path) do
        wqx_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.wqx_probe!
        wqx_export_markdown(app)
        launch.pending.should be_empty
        app.wqx_probe!
        launch.pending.should be_empty
      end
      Dir.exists?(File.join(dir, "book-markdown")).should be_false
      app.wqx_probe!
      launch.pending.size.should eq(1)
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exported book-markdown")
      wqx_exported(dir).should contain("Groceries")
      # A rename arms only the tail, as the landing did, and is a change.
      app.spec_step("rename,type:Milk,rename-commit")
      app.footer_save_state.should_not contain("exported")
    end
  end

  it "does not put a change made after the click in the export, and lands it after" do
    wqx_window do |app, launch, dir, path, second|
      app.spec_select!(second)
      wqx_hold_lock(path) do
        wqx_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.wqx_probe!
        wqx_export_markdown(app)
        app.spec_select!(second)
        wqx_frame(app) { app.spec_step("rename,type:Shopping,rename-commit") }
      end
      app.wqx_probe!
      launch.pending.size.should eq(1)
      launch.run_next
      app.jobs.apply_finished
      exported = wqx_exported(dir)
      exported.should contain("Groceries")
      exported.should_not contain("Shopping")
      app.wqx_probe!
      app.queue_waiting?.should be_false
      app.db.db.query_one("SELECT title FROM notes WHERE id = ?", second, as: String).should eq("Shopping")
    end
  end

  # A slow or busy computer: the rename alone uses the frame's budget.
  it "starts the export one probe later, and once, when the rename uses the budget" do
    wqx_window do |app, launch, _dir, path, second|
      app.spec_select!(second)
      wqx_hold_lock(path) do
        wqx_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.wqx_probe!
        wqx_export_markdown(app)
      end
      app.wqx_budget(Time::Span.zero)
      app.wqx_probe!
      launch.pending.should be_empty
      app.queue_waiting?.should be_true
      app.wqx_probe!
      launch.pending.size.should eq(1)
      launch.run_next
      app.jobs.apply_finished
      app.wqx_probe!
      launch.pending.should be_empty
      app.queue_waiting?.should be_false
      app.footer_save_state.should eq("exported book-markdown")
    end
  end

  it "runs an export at once when nothing waits, as before" do
    wqx_window do |app, launch, _dir, _path, _second|
      wqx_export_markdown(app)
      launch.pending.size.should eq(1)
    end
  end
end

# What a close left: a rename of Second and `verbs` in the queue file beside
# `path`, as the window writes them.
private def wqx_leave_queue!(path : String, second : Int64, verbs : Array(String)) : Nil
  db = Burl::Database.open(path)
  begin
    queue = Burl::WriteQueue.attach(db.db, path)
    begin
      stable = db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", second, as: String)
      queue.append!("rename", stable, "Second".to_json, "Groceries".to_json)
      verbs.each do |verb|
        queue.append!("action", "", nil, {action: verb, path: File.join(File.dirname(path), "book-#{verb}"), absolute: false}.to_json)
      end
    ensure
      Burl::WriteQueue.detach(db.db)
    end
  ensure
    db.close
  end
end

private def wqx_reopened(path : String, &)
  db = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(db.db)
    app = Burl::UI::App.new(notes, db)
    launch = WqxLaunch.new
    app.wqx_jobs = WqxJobs.new(launch.launcher)
    app.wqx_budget(1.hour)
    yield app, launch, notes
  ensure
    db.close
  end
end

# The next open, after a close left a rename and `verbs`, before its first
# landing. Yields the window, the launcher and the path.
private def wqx_left(verbs : Array(String), &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    path = File.join(dir, "book.burl")
    created = Burl::Database.create(path)
    second = Burl::Notes.new(created.db).create(nil, "Second", "a line").id
    created.save
    created.close
    wqx_leave_queue!(path, second, verbs)
    wqx_reopened(path) { |app, launch, _notes| yield app, launch, path }
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "the next open after a close left exports waiting (plan 2623 slice 5a, REVIEW 2685)" do
  it "adds the edits, runs none of the exports, and names them in the order they were clicked" do
    with_test_dir do |dir|
      path = File.join(dir, "book.burl")
      created = Burl::Database.create(path)
      second = Burl::Notes.new(created.db).create(nil, "Second", "a line").id
      created.save
      created.close
      wqx_leave_queue!(path, second, ["export-markdown", "export-html", "export-sql", "export-stripped"])
      previous = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        wqx_reopened(path) do |app, launch, notes|
          app.wqx_probe!
          notes.find(second).not_nil!.title.should eq("Groceries")
          launch.pending.should be_empty
          app.footer_save_state.should eq("not run after closing: Export Markdown, Publish HTML, Export SQL, Without attachments")
          Dir.children(dir).none?(&.starts_with?("book-export")).should be_true
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  it "keeps the line until the next change, and takes it away when a named export runs again" do
    with_test_dir do |dir|
      path = File.join(dir, "book.burl")
      created = Burl::Database.create(path)
      second = Burl::Notes.new(created.db).create(nil, "Second", "a line").id
      created.save
      created.close
      previous = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        wqx_leave_queue!(path, second, ["export-markdown"])
        wqx_reopened(path) do |app, _launch, _notes|
          app.wqx_probe!
          app.footer_save_state.should eq("not run after closing: Export Markdown")
          app.wqx_probe!
          app.footer_save_state.should eq("not run after closing: Export Markdown")
          wqx_export_markdown(app)
          app.footer_save_state.should_not contain("not run after closing")
        end
        wqx_leave_queue!(path, second, ["export-markdown"])
        wqx_reopened(path) do |app, _launch, _notes|
          app.wqx_probe!
          app.footer_save_state.should eq("not run after closing: Export Markdown")
          # The next change: typing, which the body's autosaver holds.
          app.spec_select!(second)
          app.spec_step("edit-body,type: more")
          app.wqx_probe!
          app.footer_save_state.should_not contain("not run after closing")
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  # Predicted: refused at the first try, with the lock taken just after the
  # open, it is still not run once the lock frees.
  it "runs none of them when the lock refuses the first landing" do
    wqx_left(["export-markdown"]) do |app, launch, path|
      wqx_hold_lock(path) { wqx_frame(app) { app.wqx_probe! } }
      launch.pending.should be_empty
      2.times { app.wqx_probe! }
      launch.pending.should be_empty
      app.footer_save_state.should eq("not run after closing: Export Markdown")
    end
  end

  # Predicted: the one from last time is named, and the one clicked now runs.
  it "runs an export clicked since the open, before the changes from last time landed" do
    wqx_left(["export-html"]) do |app, launch, _path|
      wqx_export_markdown(app)
      launch.pending.should be_empty
      app.wqx_probe!
      launch.pending.size.should eq(1)
      launch.run_next
      app.jobs.apply_finished
      Dir.exists?(File.join(File.dirname(app.db.path), "book-markdown")).should be_true
      Dir.exists?(File.join(File.dirname(app.db.path), "book-export-html")).should be_false
    end
  end

  # Predicted: a rename right after the open arms only the tail autosaver,
  # which the landing armed already, and still takes the line away.
  it "takes the line away at a rename made before the landing is saved" do
    wqx_left(["export-markdown"]) do |app, _launch, _path|
      2.times { app.wqx_probe! }
      app.footer_save_state.should eq("not run after closing: Export Markdown")
      app.spec_select!(app.db.db.query_one("SELECT id FROM notes WHERE title = 'Groceries'", as: Int64))
      app.spec_step("rename,type:Milk,rename-commit")
      app.wqx_probe!
      app.footer_save_state.should_not contain("not run after closing")
    end
  end

  # Predicted: the rename was added and the exports were not.
  it "counts only the changes that were added" do
    wqx_left(["export-markdown", "export-html"]) do |app, _launch, path|
      app.wqx_probe!
      app.footer_file_details.should eq("#{File.basename(path)} - 1 change from last time added")
    end
  end
end

require "./spec_helper"
require "../src/burl_ui/*"

# Import from a copy applied while changes wait for the write lock, or while
# another process holds it (plan 2623 slice 5b; ADR-0074 section 4, Paul's
# Q3): it waits in the queue behind the edits before it, and merges once, as
# Apply would. Helpers are prefixed, since every ui spec shares one binary.

class Burl::UI::App
  def wqi_open!(title : String) : Nil
    @queue_frame_budget = 1.hour
    @tree.select_item(@db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64))
    reload_body_from_tree!
  end

  # A gesture as ui.cr's frame loop runs it.
  def wqi_do(&) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { yield }
  rescue ex : Burl::Queued
    note_queued!(ex)
  end

  # File > Import from a copy, `path` picked, and Apply.
  def wqi_import!(path : String) : Nil
    @actions["import-copy"].call
    preview_copy!(path)
    wqi_do { @actions["merge-preview-apply"].call }
  end

  def wqi_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    Burl::WriteTransaction.with_busy_timeout(0) { drain_queue! }
  end

  # No landing pauses for the frame's budget: an example here counts probes,
  # and on a loaded machine the entries ahead of an import use up 8 ms.
  def wqi_unhurried! : Nil
    @queue_frame_budget = 1.hour
  end

  # Merges made, and what runs before each: where another process could take
  # the lock.
  getter wqi_merged = 0
  property wqi_before_merge : Proc(Nil)? = nil

  private def merge_copy!(request : QueuedImport) : Burl::Import::Result
    @wqi_before_merge.try(&.call)
    previous_def.tap { @wqi_merged += 1 }
  end

  def wqi_jobs=(jobs : Jobs) : Nil
    @jobs = jobs
  end

  def wqi_mode : Mode
    @mode
  end

  def wqi_mode=(mode : Mode) : Mode
    @mode = mode
  end

  def wqi_text : String
    @body_editor.text
  end

  def wqi_row : Int32
    @body_editor.cursor.row
  end

  def wqi_said : String
    @link_status.to_s
  end
end

private record WqiWindow, app : Burl::UI::App, path : String, copy : String, db : Burl::Database, lock : DB::Connection do
  def held(&) : Nil
    lock.exec "BEGIN IMMEDIATE"
    begin
      yield
    ensure
      lock.exec "ROLLBACK"
    end
  end

  def queued : Array(String)
    file = Burl::WriteQueue.path_for(path)
    File.exists?(file) ? Burl::WriteQueue.read(file).lines.map(&.kind) : [] of String
  end

  def title?(title : String) : Bool
    db.db.query_one("SELECT COUNT(*) FROM notes WHERE title = ?", title, as: Int64) == 1
  end

  def body(title : String) : String
    db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
  end

  def rename!(from : String, to : String) : Nil
    app.wqi_open!(from)
    app.wqi_do { app.spec_step("rename,type:#{to},rename-commit") }
  end

  def land! : Nil
    6.times { app.wqi_probe! }
    app.queue_waiting?.should be_false
  end
end

# The queue file's own sync runs at once: only exports wait for the spec.
private class WqiJobs < Burl::UI::Jobs
  def submit(name : String, &work : -> Proc(Nil)) : Nil
    return work.call.call if name == Burl::UI::App::QUEUE_SYNC_JOB
    super(name, &work)
  end
end

# A window on a notebook of three notes, a copy of it that has gained the
# note "From the copy", and a second connection to take the write lock with.
private def wqi_window(closes : Bool = true, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path, copy_path = File.join(dir, "n.burl"), File.join(dir, "copy.burl")
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    {"Kept", "Other", "Typed"}.each { |title| notes.create(nil, title, "a line") }
    db.save
    db.publish_copy_to(copy_path)
    copy = Burl::Database.open(copy_path)
    begin
      Burl::Notes.new(copy.db).create(nil, "From the copy", "its text")
      copy.save
    ensure
      copy.close
    end
    app = Burl::UI::App.new(notes, db)
    app.wqi_unhurried!
    begin
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection { |lock| yield WqiWindow.new(app, path, copy_path, db, lock) }
      end
    ensure
      # An example that ends the window itself leaves none to close.
      app.close_database! if closes
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "Import from a copy while another process holds the lock (plan 2623, 5b)" do
  # Predicted: Apply closes the preview and leaves one entry; the copy's
  # note arrives when the lock frees, and nothing says the preview was wrong.
  it "waits, and merges once the lock frees" do
    wqi_window do |win|
      win.held do
        win.app.wqi_import!(win.copy)
        win.queued.should eq(["action"])
        win.app.wqi_mode.should eq(Burl::UI::App::Mode::Tree)
        win.app.wqi_probe!
        win.title?("From the copy").should be_false
      end
      win.land!
      win.title?("From the copy").should be_true
      win.app.wqi_said.should_not contain("the preview showed")
      win.app.wqi_said.should_not contain("drained by something else")
    end
  end

  it "merges at once when nothing waits and the lock is free" do
    wqi_window do |win|
      win.app.wqi_import!(win.copy)
      win.queued.should be_empty
      win.title?("From the copy").should be_true
    end
  end
end

describe "Import from a copy behind waiting changes (plan 2623, 5b)" do
  # Predicted: the edits after it land too, and an action among them runs:
  # the window's rebuild takes up the same queue, and is no new open.
  it "keeps its place among the edits, and what waits behind it still runs" do
    wqi_window do |win|
      win.held do
        win.rename!("Kept", "Before")
        win.app.wqi_import!(win.copy)
        win.rename!("Other", "After")
        win.app.wqi_import!(win.copy)
        win.queued.should eq(["rename", "action", "rename", "action"])
      end
      win.land!
      {"Before", "From the copy", "After"}.each { |title| win.title?(title).should be_true }
      win.app.footer_save_state.should_not contain("not run after closing")
      win.app.footer_file_details.should_not contain("last time")
    end
  end

  # Predicted: typing goes on in the editor, on the line it was on, though
  # that line was made after the click.
  it "leaves the editor open where it was, with what was typed since" do
    wqi_window do |win|
      win.held do
        win.app.wqi_import!(win.copy)
        win.app.wqi_open!("Typed")
        win.app.wqi_do { win.app.spec_step("edit-body,type:one") }
        win.app.wqi_do { win.app.spec_step("newline,type:two") }
        win.app.wqi_probe!
      end
      text, row = win.app.wqi_text, win.app.wqi_row
      text.should contain("two")
      win.app.wqi_probe!
      win.title?("From the copy").should be_true
      win.app.wqi_mode.should eq(Burl::UI::App::Mode::EditBody)
      {win.app.wqi_text, win.app.wqi_row}.should eq({text, row})
      win.land!
      win.app.wqi_text.should eq(text)
      win.body("Typed").should eq(text)
    end
  end

  # Predicted: said in the footer, and the rename behind it lands.
  it "says so when the copy is gone by then, and lands the rest" do
    wqi_window do |win|
      win.held do
        win.app.wqi_import!(win.copy)
        win.rename!("Other", "After")
      end
      File.delete(win.copy)
      win.app.wqi_probe!
      win.app.wqi_said.should contain("could not use copy.burl")
      win.land!
      win.title?("After").should be_true
    end
  end
end

# The save zone's line at each of the next two opens, one probe on.
private def wqi_reopened(path : String) : Array(String)
  Array.new(2) do
    db = Burl::Database.open(path)
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      2.times { app.wqi_probe! }
      app.wqi_merged.should eq(0)
      app.footer_save_state
    ensure
      app.close_database!
    end
  end
end

# A merge rebuilds the window, so an import whose turn comes while a panel
# is open steps aside, and nothing waits for it (burl-coordinator,
# 2026-12-21).
describe "an import set aside for an open panel (plan 2623, 5b)" do
  # Predicted: the panel stays, no count shows, and it runs once closed.
  it "leaves the panel open and shows no count, then runs when it closes" do
    wqi_window do |win|
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      12.times { win.app.wqi_probe! }
      win.app.wqi_mode.should eq(Burl::UI::App::Mode::Settings)
      win.app.queue_waiting?.should be_false
      win.app.queue_count_line.should be_nil
      win.app.wqi_merged.should eq(0)
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      win.land!
      win.app.wqi_merged.should eq(1)
      win.title?("From the copy").should be_true
    end
  end

  # Predicted: the box's save is not refused, so it closes, and then the
  # import runs. Waiting for the box, it kept the box open for good.
  it "lets guidance save, whose box could not close otherwise" do
    wqi_window do |win|
      win.held do
        win.app.wqi_import!(win.copy)
        win.app.wqi_open!("Kept")
        win.app.wqi_do { win.app.spec_step("edit-guidance,type:Be brief") }
      end
      2.times { win.app.wqi_probe! }
      win.app.wqi_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      win.app.wqi_do { win.app.spec_step("escape") }
      win.app.wqi_mode.should eq(Burl::UI::App::Mode::Tree)
      id = win.db.db.query_one("SELECT id FROM notes WHERE title = 'Kept'", as: Int64)
      Burl::Guidance.new(win.db.db).of(id).map(&.text).should eq(["Be brief"])
      win.land!
      win.app.wqi_merged.should eq(1)
    end
  end

  it "lands typed text while a panel is left open" do
    wqi_window do |win|
      win.held do
        win.app.wqi_import!(win.copy)
        win.app.wqi_open!("Typed")
        win.app.wqi_do { win.app.spec_step("edit-body,type:typed") }
        win.app.wqi_probe!
        win.app.wqi_do { win.app.spec_step("escape") }
      end
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      3.times { win.app.wqi_probe! }
      win.body("Typed").should contain("typed")
      win.app.wqi_merged.should eq(0)
    end
  end

  # Predicted: an export clicked after the import waits for it, so the
  # copy's note is in what it writes.
  it "keeps the order clicked across the set-aside" do
    wqi_window do |win|
      pending = [] of Proc(Nil)
      win.app.wqi_jobs = WqiJobs.new(->(body : Proc(Nil)) { pending << body; nil })
      win.held do
        win.app.wqi_import!(win.copy)
        win.app.spec_step("export-markdown,browse-confirm")
      end
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      3.times { win.app.wqi_probe! }
      pending.should be_empty
      win.app.queue_waiting?.should be_false
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      3.times { win.app.wqi_probe! }
      win.app.wqi_merged.should eq(1)
      pending.size.should eq(1)
      pending.shift.call
      win.app.jobs.apply_finished
      Dir.glob(File.join(File.dirname(win.path), "n-markdown", "**", "*.md")).join(' ').should contain("From the copy")
    end
  end

  # Predicted: an export clicked while the import is aside, the lock free,
  # waits behind it too.
  it "keeps an export clicked meanwhile behind it" do
    wqi_window do |win|
      pending = [] of Proc(Nil)
      win.app.wqi_jobs = WqiJobs.new(->(body : Proc(Nil)) { pending << body; nil })
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      2.times { win.app.wqi_probe! }
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      win.app.spec_step("export-markdown,browse-confirm")
      pending.should be_empty
      4.times { win.app.wqi_probe! }
      win.app.wqi_merged.should eq(1)
      pending.size.should eq(1)
    end
  end

  # Predicted: refused as it is taken up, it waits its turn, and refused as
  # it merges, it steps aside once more: one merge either way.
  it "merges once when the lock returns as the panel closes" do
    wqi_window do |win|
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      2.times { win.app.wqi_probe! }
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      win.held { 2.times { win.app.wqi_probe! } }
      win.app.wqi_merged.should eq(0)
      taken = false
      win.app.wqi_before_merge = -> { win.app.wqi_before_merge = nil; win.lock.exec("BEGIN IMMEDIATE"); taken = true; nil }
      win.app.wqi_probe!
      # Said here: with no lock taken there is none to roll back below.
      fail "the probe never reached the merge, so nothing took the lock before it" unless taken
      win.app.wqi_merged.should eq(0)
      win.lock.exec "ROLLBACK"
      win.land!
      3.times { win.app.wqi_probe! }
      win.app.wqi_merged.should eq(1)
      win.title?("From the copy").should be_true
    end
  end

  # Predicted: the lock is free and the panel goes as the window closes,
  # and still it does not run then.
  it "does not run as the window closes, and the next open names it once" do
    wqi_window(closes: false) do |win|
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      2.times { win.app.wqi_probe! }
      win.app.leave_frame_loop?(true).should be_true
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      2.times { win.app.wqi_probe! }
      win.app.wqi_merged.should eq(0)
      win.app.close_database!
      wqi_reopened(win.path).map(&.includes?("not run after closing: Import from a copy")).should eq([true, false])
    end
  end

  it "is named once by the next open after a crash" do
    wqi_window(closes: false) do |win|
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      2.times { win.app.wqi_probe! }
      # As a kill leaves it: the queue file as it is, its lock gone.
      Burl::WriteQueue.detach(win.db.db)
      win.db.close
      wqi_reopened(win.path).map(&.includes?("not run after closing: Import from a copy")).should eq([true, false])
    end
  end
end

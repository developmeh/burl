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

# A window on a notebook of three notes, a copy of it that has gained the
# note "From the copy", and a second connection to take the write lock with.
private def wqi_window(&)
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
    begin
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection { |lock| yield WqiWindow.new(app, path, copy_path, db, lock) }
      end
    ensure
      app.close_database!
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

  # Predicted: a merge rebuilds the window, so it waits for the panel.
  it "waits for an open panel to be closed" do
    wqi_window do |win|
      win.held { win.app.wqi_import!(win.copy) }
      win.app.wqi_mode = Burl::UI::App::Mode::Settings
      2.times { win.app.wqi_probe! }
      win.title?("From the copy").should be_false
      win.app.wqi_mode.should eq(Burl::UI::App::Mode::Settings)
      win.app.wqi_mode = Burl::UI::App::Mode::Tree
      win.land!
      win.title?("From the copy").should be_true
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

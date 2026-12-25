require "./spec_helper"
require "./support/app_helpers"
require "./support/due_frames"
require "./support/todo_lines"

# The window finds what is due off its frame and lands one run a frame
# (DUE-RUN-OFF-FRAME). Every `dfr_` helper is this file's own.
class Burl::UI::App
  @dfr_now : Time? = nil

  def schedule_now : Time
    @dfr_now || previous_def
  end

  def dfr_setup!(now : Time) : Nil
    @window_w = 1280
    @window_h = 800
    @dfr_now = now
    apply_pane_row!(@splitter.position)
  end

  # The due-check's part of one frame.
  def dfr_frame! : Nil
    @elapsed += 1.0
    @frame += 1
    drain_queue!
    run_due_recipes!
  end

  # The read's answer arrives, with no frame of its own.
  def dfr_answer! : Nil
    @jobs.drain
  end

  def dfr_status : String?
    @link_status
  end

  def dfr_open!(path : String) : Nil
    open_database!(path)
  end
end

private DFR_NOW = Time.utc(2099, 1, 5, 7, 1)

private record DueFrames, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes, log : Int64,
  todo : Int64, stable : String do
  def runs : Int32
    notes.find(log).not_nil!.body.scan("ran").size
  end

  def ticked : Int32
    notes.find(todo).not_nil!.body.lines.count(&.starts_with?("x "))
  end

  def rows : Int32
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(stable).size
  end
end

# A recipe that writes a line, and a todo list this computer wrote with a
# line due for each of three days.
private def dfr_window(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    log = notes.create(nil, "Log").id
    recipe = notes.create(nil, "Count", "Recipe: Count\n  Add text \"ran\" to [[Log]]", format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
    acceptance.accept!(recipe.id)
    body = (3..5).join('\n') { |day| "Do [[Count]] due:2099-01-0#{day}" }
    todo = notes.create(nil, "Chores", body, format: "todotxt").id
    spec_typed_lines!(notes, db, todo)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.dfr_setup!(DFR_NOW)
      yield DueFrames.new(app, db, notes, log, todo, recipe.stable_id)
    ensure
      app.close_database!
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "a due check in the window" do
  it "asks on one frame and writes nothing on it" do
    dfr_window do |win|
      win.app.dfr_frame!
      win.runs.should eq(0)
      win.rows.should eq(0)
    end
  end

  it "lands one run a frame, and says once what ran" do
    dfr_window do |win|
      win.app.dfr_frame!
      win.app.dfr_answer!
      # A landing, then the frame that reads what it wrote.
      win.app.dfr_frame!
      win.runs.should eq(1)
      win.ticked.should eq(1)
      win.app.dfr_status.should be_nil
      win.app.dfr_frame!
      win.runs.should eq(1)
      win.app.dfr_frame!
      win.runs.should eq(2)
      win.app.due_frames!
      win.runs.should eq(3)
      win.ticked.should eq(3)
      win.app.dfr_status.not_nil!.should contain("Ran 3")
    end
  end

  it "reads again when the person wrote between the read and the landing" do
    dfr_window do |win|
      win.app.dfr_frame!
      win.app.dfr_answer!
      win.notes.create(nil, "Typed")
      win.app.dfr_frame!
      win.runs.should eq(0)
      win.app.due_frames!
      win.runs.should eq(3)
    end
  end

  it "claims nothing when the window leaves before a landing" do
    dfr_window do |win|
      win.app.dfr_frame!
      win.app.dfr_answer!
      other = File.join(File.dirname(win.db.path), "other.burl")
      Burl::Database.create(other).close
      left = win.db.path
      win.app.dfr_open!(other)
      win.app.due_frames!
      reader = Burl::Database.open_reader(left, read_only: true)
      begin
        Burl::Recipe::Schedule::TableRunLog.new(reader.db).list(win.stable).should be_empty
      ensure
        reader.close
      end
    end
  end
end

# The notebook of a window opened with no file: its path names where a save
# would go, and nothing is there to open a second handle on.
describe "a due check on a notebook with no file" do
  it "says nothing and fails nothing" do
    with_test_dir do |dir|
      db = Burl::Database.in_memory(File.join(dir, "untitled.burl"))
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      begin
        app.dfr_setup!(DFR_NOW)
        app.due_frames!
        app.dfr_status.should be_nil
      ensure
        app.close_database!
      end
    end
  end
end

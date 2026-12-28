require "./spec_helper"
require "./support/app_helpers"

# A run that is paused, or working through a list, is asked about before the
# window is closed or another notebook replaces this one (REVIEW 2952).
# Every `lv_` helper is this file's own: every ui spec compiles into one
# binary.
class Burl::UI::App
  def lv_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    @queue_frame_budget = 1.hour
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def lv_action!(name : String) : Nil
    @actions[name].call
  end

  def lv_click!(action : String) : Nil
    recipe_bar_act!(action)
  end

  def lv_buttons : Array(String)
    recipe_run_bar_parts[1].map(&.[0])
  end

  # A list's run: a click, the frame that says it runs, and the start.
  def lv_start_list! : Nil
    recipe_run!
    recipe_frame_drawn!
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end

  def lv_listing? : Bool
    !@recipe_kept.working.empty?
  end

  def lv_finish_list! : Nil
    20.times do
      break unless lv_listing?
      recipe_turn!(Time::Span.zero)
    end
  end

  def lv_recent!(path : String) : Nil
    open_recent!(@settings.existing_recent_paths.index!(path))
  end

  def lv_frame! : Nil
    update_leave_question
  end

  def lv_notes : Burl::Notes
    @notes
  end

  def lv_path : String
    @db.path
  end
end

private LV_PAUSED    = "Recipe: Late tasks\n  Add text \"one\" to [[Log]]\n  Add text \"two\" to [[Log]]"
private LV_UNWRITTEN = "Recipe: Late tasks\n  Tasks of [[Inbox]] with project \"home\" as home\n  Add text \"two\" to [[Log]]"
private LV_LIST      = "Recipe: Late tasks\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"
private LV_WROTE     = "Recipe: Late tasks\n  Add text \"one\" to [[Log]]\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

private record LvWindow, app : Burl::UI::App, a : String, b : String

private def lv_make(path : String, body : String) : Int64
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", "One +home\nTwo +home", format: "todotxt")
  notes.create(nil, "Today", "Walk +health", format: "todotxt")
  notes.create(nil, "Log", "Start", format: "markdown")
  recipe = notes.create(nil, "Late tasks", body, format: "recipe")
  db.save
  db.close
  recipe.id
end

# The Log note of the notebook at `path`.
private def lv_log(path : String) : String
  DB.open("sqlite3://#{URI.encode_path(path)}", &.query_one("SELECT body FROM notes WHERE title = 'Log'", as: String))
end

# A window on notebook A with its recipe open, and a notebook B beside it.
private def lv_window(body : String = LV_PAUSED, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    a, b = File.join(dir, "a.burl"), File.join(dir, "b.burl")
    recipe = lv_make(a, body)
    lv_make(b, body)
    db = Burl::Database.open(a)
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      app.lv_open!(recipe)
      app.spec_accept_recipe!.should be_true
      yield LvWindow.new(app, a, b)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

private def lv_asked(what : String, verb : String) : Array(String)
  ["A run of Late tasks is paused after line 2", "What it has written stays.",
   "If you #{what} now, the run ends and cannot be undone.", verb]
end

private LV_QUIT = {"the menu or its key" => ->(app : Burl::UI::App) { app.lv_action!("quit"); app.leave_frame_loop?(false) },
                   "the window's close"  => ->(app : Burl::UI::App) { app.leave_frame_loop?(true) }}

describe "quitting with a run paused" do
  LV_QUIT.each do |road, quit|
    it "asks first, and stays on Stay (#{road})" do
      lv_window do |win|
        win.app.lv_click!("recipe-step")
        quit.call(win.app).should be_false
        win.app.leaving_lines.should eq(lv_asked("quit", "Quit"))
        win.app.leave_stay!
        win.app.leaving_lines.should be_nil
        win.app.leave_frame_loop?(false).should be_false
        win.app.lv_buttons.should contain("continue")
      end
    end

    it "quits on Quit (#{road})" do
      lv_window do |win|
        win.app.lv_click!("recipe-step")
        quit.call(win.app)
        win.app.leave_go!
        win.app.leave_frame_loop?(false).should be_true
      end
    end
  end

  it "stays on Esc" do
    lv_window do |win|
      win.app.lv_click!("recipe-step")
      win.app.leave_frame_loop?(true)
      win.app.lv_action!("escape")
      win.app.leaving_lines.should be_nil
      win.app.leave_frame_loop?(false).should be_false
      win.app.lv_buttons.should contain("continue")
    end
  end

  it "asks again at the next quit after Stay" do
    lv_window do |win|
      win.app.lv_click!("recipe-step")
      win.app.leave_frame_loop?(true)
      win.app.leave_stay!
      win.app.leave_frame_loop?(true).should be_false
      win.app.leaving_lines.should_not be_nil
    end
  end

  it "says nothing with no run open" do
    lv_window do |win|
      win.app.leave_frame_loop?(true).should be_true
      win.app.leaving_lines.should be_nil
    end
  end

  it "says nothing when the paused run has written nothing" do
    lv_window(LV_UNWRITTEN) do |win|
      win.app.lv_click!("recipe-step")
      win.app.lv_buttons.should contain("continue") # the fixture: it is paused
      win.app.leave_frame_loop?(true).should be_true
      win.app.leaving_lines.should be_nil
    end
  end

  it "says nothing once the run is done" do
    lv_window do |win|
      win.app.lv_click!("recipe-run")
      win.app.leave_frame_loop?(true).should be_true
    end
  end
end

# The road, the words of what is about to happen, and the button that does it.
private LV_SWITCH = {
  {"Open", "open another notebook", "Open", ->(w : LvWindow) { w.app.open_database!(w.b) }},
  {"a file handed over", "open another notebook", "Open", ->(w : LvWindow) { w.app.receive_os_open!(w.b) }},
  {"a burl:// link", "open another notebook", "Open", ->(w : LvWindow) { w.app.receive_os_open!("burl://open#{w.b}") }},
  {"New", "open another notebook", "Open", ->(w : LvWindow) { w.app.new_database!(w.b.sub("b.burl", "new.burl")) }},
  {"New with no file yet", "open another notebook", "Open", ->(w : LvWindow) { w.app.lv_action!("new-empty-database") }},
  {"Save As", "save under a new name", "Save As", ->(w : LvWindow) { w.app.save_as!(w.b.sub("b.burl", "copy.burl")) }},
}

describe "another notebook with a run paused" do
  LV_SWITCH.each do |road, what, verb, go|
    it "asks first, and changes nothing on Stay (#{road})" do
      lv_window do |win|
        win.app.lv_click!("recipe-step")
        files = Dir.children(File.dirname(win.a)).select(&.ends_with?(".burl")).sort!
        go.call(win)
        win.app.leaving_lines.should eq(lv_asked(what, verb))
        win.app.leave_stay!
        win.app.lv_path.should eq(win.a)
        Dir.children(File.dirname(win.a)).select(&.ends_with?(".burl")).sort!.should eq(files)
        win.app.lv_buttons.should contain("continue")
      end
    end

    it "does it on #{verb} (#{road})" do
      lv_window do |win|
        win.app.lv_click!("recipe-step")
        go.call(win)
        win.app.leave_go!
        win.app.lv_path.should_not eq(win.a)
        win.app.leaving_lines.should be_nil
      end
    end
  end

  it "asks first from Open recent" do
    lv_window do |win|
      win.app.open_database!(win.b)
      win.app.open_database!(win.a)
      win.app.lv_open!(win.app.lv_notes.all.find!(&.title.== "Late tasks").id)
      win.app.lv_click!("recipe-step")
      win.app.lv_recent!(win.b)
      win.app.leaving_lines.should_not be_nil
      win.app.lv_path.should eq(win.a)
      win.app.leave_go!
      win.app.lv_path.should eq(win.b)
    end
  end

  it "says nothing when the notebook already open is asked for" do
    lv_window do |win|
      win.app.lv_click!("recipe-step")
      win.app.open_database!(win.a)
      win.app.leaving_lines.should be_nil
    end
  end
end

describe "leaving while a list runs" do
  # A list writes all or nothing, so with nothing written before it there is
  # nothing to lose.
  it "says nothing when nothing was written yet, and writes nothing" do
    lv_window(LV_LIST) do |win|
      win.app.lv_start_list!
      win.app.lv_listing?.should be_true # the fixture: it runs
      win.app.leave_frame_loop?(true).should be_true
      win.app.leaving_lines.should be_nil
      lv_log(win.a).should eq("Start")
      win.app.lv_finish_list! # its worker holds the notebook open
    end
  end

  it "asks when an earlier step wrote" do
    lv_window(LV_WROTE) do |win|
      win.app.lv_start_list!
      win.app.lv_listing?.should be_true # the fixture: it runs
      win.app.leave_frame_loop?(true).should be_false
      win.app.leaving_lines.should eq(["A run of Late tasks is not finished", "What it has written stays.",
                                       "If you quit now, the rest is not done and the run cannot be undone.", "Quit"])
      win.app.leave_stay!
      win.app.lv_listing?.should be_true
      win.app.lv_finish_list!
    end
  end

  # The list lands while the box is up: nothing is left to ask about, so what
  # was asked for is done.
  it "does what was asked when the list ends while it asks" do
    lv_window(LV_WROTE) do |win|
      win.app.lv_start_list!
      win.app.open_database!(win.b)
      win.app.leaving_lines.should_not be_nil # the fixture: it asks
      win.app.lv_finish_list!
      win.app.lv_frame!
      win.app.leaving_lines.should be_nil
      win.app.lv_path.should eq(win.b)
    end
  end
end

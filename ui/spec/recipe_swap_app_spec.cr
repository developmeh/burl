require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/due_frames"

# What the window keeps about recipes belongs to one notebook, and is replaced
# when another one opens (plan 430).
class Burl::UI::App
  @ws_now : Time? = nil

  def schedule_now : Time
    @ws_now || previous_def
  end

  def ws_at(now : Time) : Nil
    @ws_now = now
  end

  def ws_open!(id : Int64) : Nil
    @queue_frame_budget = 1.hour
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # What a drawn frame asks of a recipe note.
  def ws_drawn! : Nil
    refresh_recipe_lint!
    frame_verb_runs
    2.times { recipe_run_bar_parts }
  end

  # What a frame does with changes that wait, then with what is due.
  def ws_frame! : Nil
    @elapsed += HELD_PROBE_SECONDS
    @frame += 1
    Burl::WriteTransaction.with_busy_timeout(0) do
      drain_queue!
      due_frames!
    end
  end

  def ws_click!(action : String) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { recipe_bar_act!(action) }
  rescue ex : Burl::Queued
    note_queued!(ex)
  end

  def ws_buttons : Array(String)
    recipe_run_bar_parts[1].map(&.[0])
  end

  def ws_type!(words : String) : Nil
    run_script("edit-body") unless editing_body?
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    run_script("type:#{words}")
  end

  # As a merge into the open notebook ends.
  def ws_reset! : Nil
    reset_to!(Burl::Notes.new(@db.db), @db)
  end

  def ws_action!(name : String) : Nil
    @actions[name].call
  end

  def ws_notes : Burl::Notes
    @notes
  end

  def ws_db : Burl::Database
    @db
  end

  # Starts the pass that reads the names of the open recipe.
  def ws_names_pass! : Nil
    recipe_names_tick!(0.0)
    recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
  end

  # A job's work ends as it is started, and its result waits to be applied.
  def ws_jobs_at_once! : Nil
    @jobs = Burl::UI::Jobs.new(->(body : Proc(Nil)) { body.call; nil })
  end

  def ws_names_running? : Bool
    @jobs.busy?(NAMES_JOB)
  end

  def ws_land! : Nil
    @jobs.drain
  end

  # The card of the name `word` on row `row`.
  def ws_name_card(row : Int32, word : String) : String
    place = recipe_name_at(row, @body_editor.line(row).index!(word)).not_nil!
    recipe_name_card_lines(recipe_name_card_for(place)).join('\n')
  end

  # What the app keeps about recipes under a key of its own.
  def self.ws_kept_outside : Array(String)
    {{ @type.instance_vars.map(&.name.stringify) }}.select do |name|
      name.matches?(/\A(?:recipe|verb|used_by|todo_marks|name)_.*(?:key|memo|when|kept|vocab)\z/) || {"recipe_runs", "recipe_examples", "names_known", "find_notes"}.includes?(name)
    end - ["recipe_kept"]
  end
end

private WS_IDLE = ["preview", "step through", "run"]

private def ws_verb(title : String) : String
  "Verb: Tidy up {n: note}\n  Doc: Tidies a note.\n  n: The note.\n  Rename n to \"#{title}\""
end

# A notebook at `path` whose verb renames a note to `title`. Answers the
# recipe's id.
private def ws_make(path : String, title : String, schedule : Bool = false, accept : Bool = false, body : String? = nil) : Int64
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", body ? title : "a line", format: body ? "todotxt" : "markdown")
  notes.create(nil, "Other", "a line")
  notes.create(nil, "Tidy", ws_verb(title), format: "recipe")
  due = schedule ? "\n  Schedule: every day at 07:00" : ""
  recipe = notes.create(nil, "Weekly", body || %(Recipe: Weekly#{due}\n  Tidy up [[Inbox]]\n  Rename [[Other]] to "step two"), format: "recipe")
  Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id) if accept
  db.save
  db.close
  recipe.id
end

# The titles of the two notes the recipe renames.
private def ws_titles(path : String) : Array(String)
  DB.open("sqlite3://#{URI.encode_path(path)}", &.query_all("SELECT title FROM notes ORDER BY id LIMIT 2", as: String))
end

private record WsWindow, app : Burl::UI::App, a : String, b : String, recipe : Int64

# A window on notebook A with its recipe open, and a notebook B beside it.
private def ws_window(schedule = false, accept_b = false, body : String? = nil, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    a, b = File.join(dir, "a.burl"), File.join(dir, "b.burl")
    recipe = ws_make(a, "from A", schedule, accept: schedule, body: body)
    ws_make(b, "from B", schedule, accept: accept_b, body: body).should eq(recipe)
    db = Burl::Database.open(a)
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      app.ws_open!(recipe)
      app.ws_drawn!
      yield WsWindow.new(app, a, b, recipe)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a recipe after another notebook is opened" do
  {"Open"               => ->(app : Burl::UI::App, path : String) { app.open_database!(path); nil },
   "a file handed over" => ->(app : Burl::UI::App, path : String) { app.receive_os_open!(path); nil },
  }.each do |way, open|
    it "runs its own notebook's verb (#{way})" do
      ws_window do |win|
        open.call(win.app, win.b)
        win.app.ws_db.path.should eq(win.b) # the fixture: it opened
        win.app.ws_open!(win.recipe)
        win.app.ws_drawn!
        win.app.spec_accept_recipe!.should be_true
        win.app.ws_click!("recipe-run")
        ws_titles(win.b).should eq(["from B", "step two"])
        ws_titles(win.a).should eq(["Inbox", "Other"])
      end
    end
  end

  it "is drawn and checked with only its own notebook's file there" do
    ws_window do |win|
      File.delete(win.b)
      File.copy(win.a, win.b)
      win.app.open_database!(win.b)
      Dir.glob("#{win.a}*").each { |file| File.delete(file) }
      win.app.ws_open!(win.recipe)
      win.app.ws_type!(" as page")
      win.app.ws_drawn!
      win.app.ws_buttons.should eq(WS_IDLE)
    end
  end
end

describe "a run that is open when another notebook is opened" do
  # The first step has run and the second has not.
  it "ends with its notebook when stepped through (Open)" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_click!("recipe-step")
      win.app.ws_buttons.should contain("continue") # the fixture: it is paused
      win.app.open_database!(win.b)
      win.app.leave_go! # asked about first (REVIEW 2952)
      win.app.ws_open!(win.recipe)
      win.app.ws_buttons.should eq(WS_IDLE)
      2.times { win.app.ws_click!("recipe-continue") }
      ws_titles(win.a).should eq(["from A", "Other"])
      ws_titles(win.b).should eq(["Inbox", "Other"])
    end
  end

  it "ends with its notebook when stepped through (Save As)" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_click!("recipe-step")
      copy = win.b.sub("b.burl", "copy.burl")
      win.app.save_as!(copy)
      win.app.leave_go!
      win.app.ws_db.path.should eq(copy) # the fixture: it is in the copy
      win.app.ws_open!(win.recipe)
      win.app.ws_buttons.should eq(WS_IDLE)
      2.times { win.app.ws_click!("recipe-continue") }
      {win.a, copy}.each { |path| ws_titles(path).should eq(["from A", "Other"]) }
    end
  end

  it "ends with its notebook when stepped through (New)" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_click!("recipe-step")
      win.app.new_database!(win.b.sub("b.burl", "new.burl"))
      win.app.leave_go!
      notes = win.app.ws_notes
      made = 0_i64
      while made < win.recipe
        made = notes.create(nil, "One", "Recipe: One\n  Not a step", format: "recipe").id
      end
      made.should eq(win.recipe)
      win.app.ws_open!(made)
      win.app.ws_buttons.should eq(WS_IDLE)
    end
  end

  # A notebook with no file yet: its path is only the name it would save to.
  it "ends with its notebook when stepped through (New, with no file yet)" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_click!("recipe-step")
      win.app.ws_action!("new-empty-database")
      win.app.leave_go!
      File.exists?(win.app.ws_db.path).should be_false # the fixture: nothing was written
      win.app.ws_db.path.should_not eq(win.a)
      notes = win.app.ws_notes
      made = 0_i64
      while made < win.recipe
        made = notes.create(nil, "One", "Recipe: One\n  Not a step", format: "recipe").id
      end
      made.should eq(win.recipe)
      win.app.ws_open!(made)
      win.app.ws_buttons.should eq(WS_IDLE)
    end
  end

  it "ends with its notebook when it is a preview" do
    ws_window do |win|
      win.app.ws_click!("recipe-preview")
      win.app.ws_buttons.should_not eq(WS_IDLE) # the fixture: it is open
      win.app.open_database!(win.b)
      win.app.ws_open!(win.recipe)
      win.app.ws_buttons.should eq(WS_IDLE)
    end
  end

  # It waits in A's own queue, for the next time A is open.
  it "stays with its notebook when it waits for the write lock" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_db.save # the accept is on disk before the lock is taken
      DB.open("sqlite3://#{URI.encode_path(win.a)}") do |other|
        other.using_connection do |lock|
          lock.exec "BEGIN IMMEDIATE"
          win.app.ws_click!("recipe-run")
          win.app.queue_waiting?.should be_true # the fixture: it waits
          win.app.open_database!(win.b)
          lock.exec "ROLLBACK"
        end
      end
      win.app.ws_db.path.should eq(win.b)
      win.app.ws_open!(win.recipe)
      3.times { win.app.ws_frame! }
      ws_titles(win.b).should eq(["Inbox", "Other"])
      ws_titles(win.a).should eq(["Inbox", "Other"])
      Burl::WriteQueue.read(Burl::WriteQueue.path_for(win.a)).lines.map(&.kind).should eq(["action"])
    end
  end

  # A merge puts the same notebook back into the window.
  it "stays paused when its own notebook is read again" do
    ws_window do |win|
      win.app.spec_accept_recipe!.should be_true
      win.app.ws_click!("recipe-step")
      win.app.ws_reset!
      win.app.ws_open!(win.recipe)
      win.app.ws_buttons.should contain("continue")
    end
  end
end

describe "a scheduled recipe after another notebook is opened" do
  it "waits for its own notebook's acceptance" do
    ws_window(schedule: true) do |win|
      win.app.ws_at(Time.utc(2099, 1, 5, 7, 1))
      win.app.ws_frame!
      ws_titles(win.a).should eq(["from A", "step two"]) # the fixture: A's is accepted and due
      win.app.open_database!(win.b)
      win.app.ws_open!(win.recipe)
      win.app.ws_drawn!
      win.app.ws_at(Time.utc(2099, 1, 5, 7, 2))
      2.times { win.app.ws_frame! }
      ws_titles(win.b).should eq(["Inbox", "Other"])
      win.app.recipe_run_bar_parts[2].should eq("schedule not accepted")
    end
  end

  it "runs with its own notebook's verb once it is accepted there" do
    ws_window(schedule: true, accept_b: true) do |win|
      win.app.open_database!(win.b)
      win.app.ws_open!(win.recipe)
      win.app.ws_drawn!
      win.app.ws_at(Time.utc(2099, 1, 5, 7, 1))
      win.app.ws_frame!
      ws_titles(win.b).should eq(["from B", "step two"])
      ws_titles(win.a).should eq(["Inbox", "Other"])
    end
  end
end

# The task in Inbox is the only text that differs.
private WS_NAMED = "Recipe: Weekly\n  Tasks of [[Inbox]] with status \"open\" as late\n  Rename [[Other]] to \"{late}\""

describe "a recipe's names after another notebook is opened" do
  it "have no value until its own notebook is read" do
    ws_window(body: WS_NAMED) do |win|
      win.app.ws_names_pass!
      win.app.ws_land!
      win.app.ws_name_card(1, "late").should contain("from A") # the fixture: a card shows the task
      win.app.open_database!(win.b)
      win.app.ws_open!(win.recipe)
      win.app.ws_name_card(1, "late").should_not contain("from A")
      win.app.ws_names_pass!
      win.app.ws_land!
      win.app.ws_name_card(1, "late").should contain("from B")
    end
  end

  it "take nothing from a pass that ended in the first" do
    ws_window(body: WS_NAMED) do |win|
      win.app.ws_jobs_at_once!
      win.app.ws_names_pass!
      win.app.ws_names_running?.should be_true
      win.app.open_database!(win.b)
      win.app.ws_open!(win.recipe)
      win.app.ws_land!
      win.app.ws_name_card(1, "late").should_not contain("from A")
    end
  end
end

# A new answer goes there, and is replaced with its notebook.
describe "what the window keeps about recipes" do
  it "is all in RecipeKept" do
    Burl::UI::App.ws_kept_outside.should eq([] of String)
  end
end

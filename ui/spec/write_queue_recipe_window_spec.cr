require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# A run by hand clicked while changes wait for the write lock, or while
# another process holds it (plan 2623 slice 5b; ADR-0074 section 4, Paul's
# Q3): the run waits in the queue behind the edits before it, and runs once,
# as its click would.

class Burl::UI::App
  def wqr_open!(title : String) : Nil
    @queue_frame_budget = 1.hour
    @tree.select_item(@db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64))
    reload_body_from_tree!
  end

  # A gesture as ui.cr's frame loop runs it.
  def wqr_do(&) : Nil
    Burl::WriteTransaction.with_busy_timeout(0) { yield }
  rescue ex : Burl::Queued
    note_queued!(ex)
  end

  def wqr_click!(action : String) : Nil
    wqr_do { recipe_bar_act!(action) }
  end

  def wqr_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    Burl::WriteTransaction.with_busy_timeout(0) { drain_queue! }
  end

  def wqr_status : String
    recipe_run_bar_parts[2]
  end

  def wqr_said : String?
    @link_status
  end

  def wqr_text : String
    @body_editor.text
  end

  def wqr_undo! : Nil
    wqr_do { @actions["undo"].call }
  end
end

private WQR_STEPS = %(  Make markdown note "First" under [[Lists]]\n  Make markdown note "Second" under [[Lists]])

private record WqrWindow, app : Burl::UI::App, path : String, db : Burl::Database, lock : DB::Connection do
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

  def made : Array(String)
    titles("title IN ('First', 'Second') ORDER BY title")
  end

  def titles(where : String) : Array(String)
    db.db.query_all("SELECT title FROM notes WHERE #{where}", as: String)
  end

  def rename!(from : String, to : String) : Nil
    app.wqr_open!(from)
    app.wqr_do { app.spec_step("rename,type:#{to},rename-commit") }
  end

  # Probes until nothing waits.
  def land! : Nil
    6.times { app.wqr_probe! }
    app.queue_waiting?.should be_false
  end
end

private def wqr_env(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    yield File.join(dir, "n.burl")
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

private def wqr_make!(path : String, list : Bool) : Burl::Database
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  {"Lists", "Kept", "Other"}.each { |title| notes.create(nil, title, "a line") }
  recipe = notes.create(nil, "Weekly", "Recipe: Weekly\n" + WQR_STEPS, format: "recipe")
  Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
  if list
    notes.create(nil, "Inbox", "One\nTwo", format: "todotxt")
    notes.create(nil, "Later", "Three", format: "todotxt")
    file = notes.create(nil, "File", "Recipe: File\n  Tasks of [[Inbox]] as all\n  Move all to [[Later]]", format: "recipe")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(file.id)
  end
  db.save
  db
end

# A window on an accepted recipe of two steps, and a second connection to
# take the write lock with.
private def wqr_window(list : Bool = false, &)
  wqr_env do |path|
    db = wqr_make!(path, list)
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      app.wqr_open!("Weekly")
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection { |lock| yield WqrWindow.new(app, path, db, lock) }
      end
    ensure
      app.close_database!
    end
  end
end

describe "a run clicked while another process holds the lock (plan 2623, 5b)" do
  # Predicted: one entry, no step of its own beside it, and both notes once.
  it "waits, and runs once when the lock frees" do
    wqr_window do |win|
      win.held do
        win.app.wqr_click!("recipe-run")
        win.queued.should eq(["action"])
        win.app.wqr_probe!
        win.made.should be_empty
      end
      win.land!
      win.made.should eq(["First", "Second"])
      win.app.wqr_status.should start_with("done")
    end
  end

  # Predicted: nothing shows at the click, so a person clicks again; the
  # recipe still runs once, by any gesture after a waiting run.
  it "runs once however often it is clicked" do
    wqr_window do |win|
      win.held do
        {"recipe-run", "recipe-run", "recipe-step"}.each { |action| win.app.wqr_click!(action) }
        win.queued.should eq(["action"])
      end
      win.land!
      win.titles("title LIKE 'First%' OR title LIKE 'Second%'").size.should eq(2)
    end
  end

  # Predicted: a run from the queue ends before what waits behind it lands,
  # so its list does not wait for a frame.
  it "runs its list at once, though a click's list waits for its frame" do
    wqr_window(list: true) do |win|
      win.app.wqr_open!("File")
      win.app.lists_shown_first = true
      win.held { win.app.wqr_click!("recipe-run") }
      win.land!
      win.db.db.query_one("SELECT body FROM notes WHERE title = 'Later'", as: String).should contain("Two")
    end
  end

  it "runs at once when nothing waits and the lock is free" do
    wqr_window do |win|
      win.app.wqr_click!("recipe-run")
      win.queued.should be_empty
      win.made.should eq(["First", "Second"])
    end
  end
end

describe "a run clicked behind waiting changes (plan 2623, 5b)" do
  # Predicted: the rename before the click lands, then the run, then the
  # rename after it; undo takes the run back whole.
  it "lands between the edits before it and the edits after it" do
    wqr_window do |win|
      win.held do
        win.rename!("Kept", "Before")
        win.app.wqr_open!("Weekly")
        win.app.wqr_click!("recipe-run")
        win.rename!("Other", "After")
        win.queued.should eq(["rename", "action", "rename"])
      end
      win.app.wqr_probe!
      win.titles("title IN ('Before', 'After', 'First', 'Second') ORDER BY title").should eq(["Before", "First", "Second"])
      win.land!
      win.titles("title = 'After'").should eq(["After"])
      win.app.wqr_undo!
      win.made.should be_empty
    end
  end

  # Predicted: the clicked recipe runs, the open note stays open, and the
  # panel says how it went when the recipe is opened.
  it "runs the recipe it was clicked on when another note is open by then" do
    wqr_window do |win|
      win.held do
        win.app.wqr_click!("recipe-run")
        win.app.wqr_open!("Kept")
      end
      win.land!
      win.made.should eq(["First", "Second"])
      win.app.wqr_text.should eq("a line")
      win.app.wqr_open!("Weekly")
      win.app.wqr_status.should start_with("done")
    end
  end

  # Predicted: typing kept behind the run is still in the editor after the
  # run's reload, and in the notebook once it lands.
  it "leaves typing made after the click in the editor and the note" do
    wqr_window do |win|
      win.held do
        win.app.wqr_click!("recipe-run")
        win.app.wqr_open!("Kept")
        win.app.wqr_do { win.app.spec_step("edit-body,type:typed") }
        win.app.wqr_probe!
      end
      win.app.wqr_probe!
      win.made.should eq(["First", "Second"])
      win.app.wqr_text.should contain("typed")
      win.land!
      win.app.wqr_text.should contain("typed")
      win.db.db.query_one("SELECT body FROM notes WHERE title = 'Kept'", as: String).should contain("typed")
    end
  end

  it "does not run a recipe another program changed since the click" do
    wqr_window do |win|
      win.held { win.app.wqr_click!("recipe-run") }
      other = Burl::Database.open(win.path)
      begin
        notes = Burl::Notes.new(other.db)
        id = other.db.query_one("SELECT id FROM notes WHERE title = 'Weekly'", as: Int64)
        notes.set_body(id, "Recipe: Weekly\n  Archive [[Kept]]")
      ensure
        other.close
      end
      win.land!
      win.made.should be_empty
      win.titles("title = 'Kept' AND archived = 1").should be_empty
      win.app.wqr_said.to_s.should contain("changed since this run started")
    end
  end
end

describe "stepping through while the lock is held (plan 2623, 5b)" do
  # Predicted: the step runs and pauses, and the rename behind it lands
  # without waiting for the rest of the run.
  it "runs the one step, and lets what waits behind it land" do
    wqr_window do |win|
      win.held do
        win.app.wqr_click!("recipe-step")
        win.rename!("Other", "After")
      end
      win.land!
      win.made.should eq(["First"])
      win.titles("title = 'After'").should eq(["After"])
      win.app.wqr_open!("Weekly")
      win.app.wqr_status.should eq("step 1 of 2  .  real run, paused")
    end
  end

  # Predicted: two clicks are two steps, and a third, with no step left, is
  # no second run.
  it "runs a step for each click, and starts no second run" do
    wqr_window do |win|
      win.held { 3.times { win.app.wqr_click!("recipe-step") } }
      win.land!
      win.titles("title LIKE 'First%' OR title LIKE 'Second%'").size.should eq(2)
    end
  end

  it "says so when an edit was made after a step that still waits" do
    wqr_window do |win|
      win.held do
        win.app.wqr_click!("recipe-step")
        win.rename!("Other", "After")
        win.app.wqr_open!("Weekly")
        win.app.wqr_click!("recipe-step")
        win.queued.should eq(["action", "rename"])
        win.app.wqr_said.to_s.should contain("An edit was made after this run started")
      end
    end
  end

  # Predicted: stop, which writes nothing, is at once, so the waiting
  # continue finds no run to go on with.
  it "does not go on with a run stopped while its continue waited" do
    wqr_window do |win|
      win.app.wqr_click!("recipe-step")
      win.held do
        win.app.wqr_click!("recipe-continue")
        win.queued.should eq(["action"])
        win.app.wqr_click!("recipe-stop")
      end
      win.land!
      win.made.should eq(["First"])
    end
  end
end

describe "a run a close left waiting (plan 2623, 5b; Paul, REVIEW 2816)" do
  # Predicted: the next open does not run it, and names it by its recipe,
  # until it is run again.
  it "is not run by the next open, which names it" do
    wqr_env do |path|
      db = wqr_make!(path, list: false)
      stable = db.db.query_one("SELECT stable_id FROM notes WHERE title = 'Weekly'", as: String)
      queue = Burl::WriteQueue.attach(db.db, path)
      queue.append!("action", "", nil,
        Burl::UI::App::QueuedRecipe.new(stable, "Weekly", "recipe-run", "any", true).to_json)
      Burl::WriteQueue.detach(db.db)
      db.close
      db = Burl::Database.open(path)
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      begin
        app.wqr_open!("Weekly")
        2.times { app.wqr_probe! }
        db.db.query_all("SELECT title FROM notes WHERE title = 'First'", as: String).should be_empty
        app.footer_save_state.should eq("not run after closing: Run Weekly")
        app.wqr_click!("recipe-run")
        app.footer_save_state.should_not contain("not run after closing")
      ensure
        app.close_database!
      end
    end
  end
end

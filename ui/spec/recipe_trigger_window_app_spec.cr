require "./spec_helper"
require "./support/app_helpers"

# A `Trigger:` recipe starts in the window two seconds after the change that
# calls for it (plan 430, slice TRIGGER). Every `trigwin_` helper is this
# file's own.
class Burl::UI::App
  @trigwin_now : Time? = nil

  def schedule_now : Time
    @trigwin_now || previous_def
  end

  def trigwin_real_clock! : Nil
    @trigwin_now = nil
  end

  def trigwin_setup!(now : Time) : Nil
    @window_w = 1280
    @window_h = 800
    @trigwin_now = now
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
  end

  # The triggered check's part of a frame, `seconds` after the last one.
  def trigwin_frame!(seconds : Float64 = 3.0) : Nil
    @elapsed += seconds
    @frame += 1
    @trigwin_now = @trigwin_now.try(&.+(seconds.seconds))
    drain_queue!
    run_due_recipes!
    run_triggered_recipes!
  end

  # Frames, a minute apart at most, until nothing is left to work out or to run.
  def trigwin_finish! : Nil
    # Long enough to pass the floor of a minute and then work a list off.
    40.times do
      recipe_frame_drawn!
      recipe_frame_shown!(false)
      recipe_start_shown_list!
      recipe_turn!(1.second) unless @recipe_kept.working.empty?
      trigwin_frame!
    end
  end

  def trigwin_working? : Bool
    !@recipe_kept.working.empty?
  end

  def trigwin_status : String?
    @link_status
  end

  def trigwin_leave! : Nil
    recipe_abandon_work!
  end

  def trigwin_open!(path : String) : Nil
    open_database!(path)
  end

  def trigwin_count(id : Int64) : Int32
    @notes.find(id).not_nil!.body.lines.count(&.presence)
  end

  def trigwin_accept!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept!
    recipe_accept_confirm!
  end

  def trigwin_edit!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    @mode = Mode::EditBody
  end

  def trigwin_show!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def trigwin_reload! : Nil
    reload_from_disk!
  end

  def trigwin_confirm!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept_confirm!
  end

  def trigwin_open_accept!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept!
  end

  def trigwin_accept_lines : Array(String)
    recipe_accept_lines.map(&.[1])
  end

  def trigwin_bar : String?
    recipe_run_bar_parts[2]
  end

  def trigwin_buttons : Array(String)
    recipe_run_bar_parts[1].map(&.[0])
  end

  # As a day at the ceiling would leave it.
  def trigwin_hold!(recipe : Burl::Note) : Nil
    entries = trigger_seen.read
    entries[recipe.stable_id].held_on = schedule_now.to_s("%F")
    trigger_seen.write(entries)
  end

  def trigwin_stop! : Nil
    @actions["recipe-stop"].call
  end

  def trigwin_go_on! : Nil
    @actions["recipe-go-on"].call
  end

  def trigwin_history(id : Int64) : Array(String)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_history_lines
  end

  # The bar's first word and each row's last, with the history opened.
  def trigwin_history_words(id : Int64) : {String, Array(String)}
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_schedule!
    {recipe_bar_word, recipe_history_rows.map(&.note)}
  end

  def trigwin_heading(id : Int64) : String
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_history_heading
  end

  def trigwin_stop_editing! : Nil
    @mode = Mode::Tree
  end
end

private TRIGWIN_NOW = Time.utc(2099, 1, 5, 7, 1)

# A note keeps its time in UTC: the instant this computer's clock read
# `TRIGWIN_NOW`'s time.
private def trigwin_kept : String
  Time.local(2099, 1, 5, 7, 1).to_utc.to_s("%FT%T.%3NZ")
end

private TRIGWIN_LINE = "Recipe: %s\n  Trigger: the notes under [[Trial]] change\n"

private record TrigWin, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes, trial : Int64 do
  def note(title : String, body : String = "", under : Int64? = nil, format : String = "markdown") : Int64
    notes.create(under, title, body: body, format: format).id
  end

  def recipe(title : String, steps : String) : Burl::Note
    notes.create(nil, title, body: (TRIGWIN_LINE % title) + steps, format: "recipe")
  end

  # Appends a line to `into` on every run.
  def counter(into : Int64) : Burl::Note
    recipe("Count", "  Add text \"ran\" to [[Log]]")
  end

  def accept(recipe : Burl::Note) : Nil
    app.trigwin_accept!(recipe.id)
    Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_true
  end

  def lines(id : Int64) : Int32
    notes.find(id).not_nil!.body.lines.count(&.presence)
  end

  def outcomes(recipe : Burl::Note) : Array(String)
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(recipe.stable_id).map(&.outcome)
  end
end

private def trigger_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  state_home = ENV["XDG_STATE_HOME"]?
  with_test_dir do |dir|
    # What is seen under watched notes goes with the example.
    ENV["XDG_STATE_HOME"] = File.join(dir, "state")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    trial = notes.create(nil, "Trial").id
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.trigwin_setup!(TRIGWIN_NOW)
      yield TrigWin.new(app, db, notes, trial)
    ensure
      app.trigwin_leave!
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    state_home ? (ENV["XDG_STATE_HOME"] = state_home) : ENV.delete("XDG_STATE_HOME")
  end
end

describe "a triggered recipe in the window" do
  it "runs a recipe after its own wait, not after one for the whole window" do
    trigger_window do |win|
      log = win.note("Log")
      slow = win.note("Slow log")
      quick = win.counter(log)
      late = win.recipe("Late", "  Wait: 15 seconds\n  Add text \"ran\" to [[Slow log]]")
      win.accept(quick)
      win.accept(late)
      # The time the note keeps is the one the wait is counted from.
      win.db.db.exec("UPDATE notes SET updated_at = ? WHERE id = ?", trigwin_kept,
        win.note("Page", under: win.trial))
      win.app.trigwin_frame!(0.1)
      win.lines(log).should eq(0)
      win.app.trigwin_frame!(0.3)
      win.lines(log).should eq(1)
      win.app.trigwin_frame!(10.0)
      win.lines(slow).should eq(0)
      win.app.trigwin_frame!(6.0)
      win.lines(slow).should eq(1)
    end
  end

  # Accept is where what is already there counts as seen.
  it "starts nothing for what was there when it was accepted" do
    trigger_window do |win|
      log = win.note("Log")
      recipe = win.counter(log)
      win.note("Before", under: win.trial)
      win.accept(recipe)
      win.app.trigwin_finish!
      win.lines(log).should eq(0)
    end
  end

  it "waits while a note is being typed in" do
    trigger_window do |win|
      log = win.note("Log")
      recipe = win.counter(log)
      win.accept(recipe)
      page = win.note("Page", under: win.trial)
      win.app.trigwin_edit!(page)
      win.app.trigwin_finish!
      win.lines(log).should eq(0)
      win.app.trigwin_stop_editing!
      win.app.trigwin_finish!
      win.lines(log).should eq(1)
    end
  end

  it "says nothing of a run that had nothing to change" do
    trigger_window do |win|
      recipe = win.recipe("Tidy", "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]")
      win.note("Inbox", format: "todotxt")
      win.note("Today", format: "todotxt")
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_finish!
      win.app.trigwin_status.to_s.should_not contain("Ran")
      win.outcomes(recipe).should be_empty
    end
  end

  # A list is worked out off the window, and what that run writes is as seen
  # as what a run finished at once writes: here its own, under Trial.
  it "takes what a run worked off the window wrote as seen" do
    trigger_window do |win|
      # The line added to Log shows a second run, which would move nothing.
      log = win.note("Log")
      recipe = win.recipe("Tidy", "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]" \
                                  "\n  Add text \"ran\" to [[Log]]")
      win.note("Inbox", "One +home\nTwo +home", format: "todotxt")
      today = win.note("Today", under: win.trial, format: "todotxt")
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_frame!
      win.app.trigwin_frame!
      win.app.trigwin_working?.should be_true
      win.app.trigwin_finish!
      win.lines(today).should eq(2)
      win.lines(log).should eq(1)
      win.outcomes(recipe).should eq(["ran"])
    end
  end

  # Handed back before it wrote, its change still waits: the run is due again.
  it "runs again when the window left before it wrote" do
    trigger_window do |win|
      recipe = win.recipe("Tidy", "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]")
      win.note("Inbox", "One +home", format: "todotxt")
      today = win.note("Today", format: "todotxt")
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_frame!
      win.app.trigwin_frame!
      win.app.trigwin_working?.should be_true
      win.app.trigwin_leave!
      win.lines(today).should eq(0)
      win.app.trigwin_finish!
      win.lines(today).should eq(1)
    end
  end

  # The run is handed back as the window goes to another notebook: the mark
  # to run again is the first notebook's, and nothing is kept for the second.
  it "runs again in its own notebook when another was opened before it wrote" do
    trigger_window do |win|
      recipe = win.recipe("Tidy", "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]")
      win.note("Inbox", "One +home", format: "todotxt")
      today = win.note("Today", format: "todotxt")
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_frame!
      win.app.trigwin_frame!
      win.app.trigwin_working?.should be_true
      first = win.db.path
      other = File.join(File.dirname(first), "other.burl")
      Burl::Database.create(other).close
      win.app.trigwin_open!(other)
      win.app.trigwin_finish!
      # Nothing reached for the notebook after it was closed: that opens a
      # connection nobody closes.
      held = Dir.glob("/proc/self/fd/*").compact_map { |fd| File.readlink?(fd) }
      held.count(&.starts_with?(first)).should eq(0)
      Burl::Recipe::Trigger::Seen.new(first).read[recipe.stable_id].again?.should be_true
      File.exists?(Burl::Recipe::Trigger::Seen.new(other).path).should be_false
      win.app.trigwin_open!(first)
      win.app.trigwin_finish!
      win.app.trigwin_count(today).should eq(1)
    end
  end

  # Condition a of security-coordinator's page: the window and the timer alone
  # start one.
  it "is started by one file of the window" do
    callers = Dir.glob(File.join(__DIR__, "..", "src", "**", "*.cr")).select do |file|
      File.read(file).includes?("Trigger.run_due!(")
    end
    callers.map { |file| File.basename(file) }.should eq(["app_recipe_trigger.cr"])
  end
end

# What the bar, the accept panel and the history say (REVIEW 2982).
describe "the words of a triggered recipe in the window" do
  it "says on the bar what it runs on" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.accept(recipe)
      win.app.trigwin_bar.should eq("runs when notes under Trial change")
    end
  end

  # Accepting is off for a plain run, and on for what starts by itself: the
  # bar says so, which is what puts "read and accept" on it.
  it "says on the bar that one nobody accepted is not accepted" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.app.trigwin_show!(recipe.id)
      win.app.trigwin_bar.should eq("not accepted")
    end
  end

  it "says at the accept when it runs by itself, in a panel of its own" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.app.trigwin_open_accept!(recipe.id)
      win.app.trigwin_buttons.should contain("accept")
      win.app.trigwin_accept_lines.should contain(Burl::Recipe::Trigger::Words.accept("Trial"))
      Burl::Recipe::Acceptance.new(win.db.db, win.notes).accepted?(recipe.id).should be_false
    end
  end

  it "says at the accept how long it waits and how often it may run" do
    trigger_window do |win|
      plain = win.counter(win.note("Log"))
      win.app.trigwin_open_accept!(plain.id)
      Burl::Recipe::Trigger::Words.pace(BurlRecipe::Trigger::DEFAULT_WAIT, Burl::Recipe::Trigger::FLOOR_SECONDS.seconds,
        Burl::Recipe::Trigger::DAY_CEILING).each { |line| win.app.trigwin_accept_lines.should contain(line) }
      said = win.recipe("Said", "  Wait: 15 seconds\n  Limit: once every 10 seconds\n" \
                                "  Limit: 1000 runs a day\n  Add text \"ran\" to [[Log]]")
      win.app.trigwin_open_accept!(said.id)
      Burl::Recipe::Trigger::Words.pace(15.seconds, 10.seconds, 1000).each { |line| win.app.trigwin_accept_lines.should contain(line) }
    end
  end

  it "accepts nothing on a confirm with no panel open" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.app.trigwin_confirm!(recipe.id)
      Burl::Recipe::Acceptance.new(win.db.db, win.notes).accepted?(recipe.id).should be_false
      win.app.trigwin_status.to_s.should start_with("Open read and accept first")
      win.accept(recipe)
    end
  end

  it "says it is held, and runs what waited after go on" do
    trigger_window do |win|
      log = win.note("Log")
      recipe = win.counter(log)
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_hold!(recipe)
      win.app.trigwin_finish!
      win.lines(log).should eq(0)
      win.app.trigwin_bar.to_s.should start_with("held: ran ")
      win.app.trigwin_buttons.should contain("go on")
      win.app.trigwin_go_on!
      win.app.trigwin_finish!
      win.lines(log).should eq(1)
      win.app.trigwin_buttons.should_not contain("go on")
    end
  end

  it "offers stop while it runs by itself, and go on once stopped" do
    trigger_window do |win|
      log = win.note("Log")
      recipe = win.counter(log)
      win.accept(recipe)
      win.note("Page", under: win.trial)
      # One frame: stop is offered for a minute after a run.
      win.app.trigwin_frame!(0.5)
      win.lines(log).should eq(1)
      win.app.trigwin_show!(recipe.id)
      win.app.trigwin_buttons.should contain("stop")
      win.app.trigwin_stop!
      win.app.trigwin_bar.to_s.should eq("stopped by you")
      win.app.trigwin_buttons.should_not contain("stop")
      win.note("Second", under: win.trial)
      win.app.trigwin_finish!
      win.lines(log).should eq(1)
      win.app.trigwin_go_on!
      win.app.trigwin_finish!
      win.lines(log).should eq(2)
    end
  end

  it "lists under a history row what made it run" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_finish!
      win.app.trigwin_history(recipe.id).should contain(%("Page" added, writer not recorded))
    end
  end

  it "calls the history RUNS and says what each run wrote" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.accept(recipe)
      win.note("Page", under: win.trial)
      win.app.trigwin_finish!
      win.app.trigwin_history_words(recipe.id).should eq({"RUNS", ["wrote 1 change"]})
    end
  end

  # The heading of the history is the line that makes it run.
  it "heads the history with the Trigger line" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.app.trigwin_heading(recipe.id).should start_with("Trigger: the notes under [[")
    end
  end
end

describe "a triggered recipe whose watched note is put away, in the window" do
  it "says on the bar why it does not run" do
    trigger_window do |win|
      recipe = win.counter(win.note("Log"))
      win.accept(recipe)
      win.notes.set_archived(win.trial, true)
      win.app.trigwin_reload!
      win.app.trigwin_bar.should eq("does not run: Trial is archived")
    end
  end
end

# The waits and spacings are in milliseconds, so the window's clock must be.
describe "the clock a triggered recipe is run by" do
  it "moves between two looks a few milliseconds apart" do
    trigger_window do |win|
      win.app.trigwin_real_clock!
      before = win.app.schedule_now
      sleep 20.milliseconds
      (win.app.schedule_now - before).should be >= 20.milliseconds
    end
  end
end

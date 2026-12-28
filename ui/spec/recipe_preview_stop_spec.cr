require "./spec_helper"
require "./support/app_helpers"

# A preview that goes through a list is worked out off the frame, on a
# read-only handle of its own. Before 2026-12-22 nothing could stop one:
# the window forgot it, and the work went on to its end with its plan and
# its handle, or stood still for good once its 4096 reports were full (plan
# 430). Each example counts the handles open on the notebook, so it shows
# that the work ended, and not only that the window forgot it. Every `ps_`
# helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def ps_open!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_runs_follow_selection!
  end

  # Starts a preview that waits after its third item.
  def ps_preview_held!(id : Int64) : RecipeCounting
    ps_open!(id)
    recipe_count_pause!(3)
    recipe_preview!
    recipe_count_paused!
    recipe_run_state.not_nil!.counting.not_nil!
  end

  def ps_edit!(row : Int32, text : String) : Nil
    @body_editor.replace_line(row, text)
  end

  def ps_plan : Array(Burl::Recipe::Run::Step)
    recipe_plan.as(Array(Burl::Recipe::Run::Step))
  end

  def ps_text : String
    @body_editor.text
  end
end

private PS_RECIPE = "Recipe: Move them\n  Tasks of [[Inbox]] as new\n  Move new to [[Today]]"

# How many connections are open on the notebook, counted by their handles on
# its `-wal` file. Its main file counts wrong: SQLite keeps the handle of a
# connection that closed while another one holds a lock, and gives it to the
# next to open, so one stays after every reader is closed.
private def ps_handles(path : String) : Int32
  Dir.children("/proc/self/fd").count { |fd| (File.readlink("/proc/self/fd/#{fd}") rescue "").starts_with?("#{path}-wal") }
end

# A verb that goes on with the rest twice, so its work doubles with every
# item: allowed, with no mark (Paul, 2026-12-22).
private PS_TWICE = "Recipe: Move them\n  Tasks of [[Inbox]] as new\n  Twice new\n\n" \
                   "Verb: Twice {ts: tasks}\n  Doc: Moves the first, then goes on two times.\n  ts: the tasks\n" \
                   "  Decompose ts as t and others\n  Move t to [[Today]]\n  Twice others\n  Twice others\n\n" \
                   "Verb: Twice {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks"

# An app on a notebook whose recipe moves `items` tasks, its recipe's id,
# another note's, and how many handles are open before any preview. The
# block has no type: naming App there, which other specs subclass, crashes
# the compiler on the whole binary.
private def ps_app(items : Int32, text : String = PS_RECIPE, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", Array.new(items) { |i| "Task #{i}" }.join("\n"), format: "todotxt")
    notes.create(nil, "Today", "", format: "todotxt")
    other = notes.create(nil, "Other", "Text")
    recipe = notes.create(nil, "Move them", text, format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    yield app, recipe.id, other.id, ps_handles(db.path)
  end
end

# Waits for the preview's work to end: a second is far more than one item
# takes, and work that goes on or stands still raises here.
private def ps_ended!(app : Burl::UI::App) : Nil
  app.jobs.drain(10.seconds)
  app.jobs.busy?(Burl::UI::App::RECIPE_PREVIEW_JOB).should be_false
end

describe "stopping a preview that goes through a list" do
  # Predicted for each: the work holds one more handle while it waits at
  # its third item, and none once it is stopped.
  it "ends the work when the panel is closed" do
    ps_app(20) do |app, recipe, _, before|
      app.ps_preview_held!(recipe)
      ps_handles(app.db.path).should be > before
      app.recipe_close!
      ps_ended!(app)
      ps_handles(app.db.path).should eq before
      app.recipe_run_state.should be_nil
    end
  end

  # Predicted: each stop closes its own, so five leave no more than one does.
  it "leaves nothing open after five stops in a row" do
    ps_app(20) do |app, recipe, _, before|
      5.times do
        app.ps_preview_held!(recipe)
        ps_handles(app.db.path).should eq before + 1
        app.recipe_close!
        ps_ended!(app)
        ps_handles(app.db.path).should eq before
      end
    end
  end

  it "ends the work, and closes the panel, when the recipe is edited" do
    ps_app(20) do |app, recipe, _, before|
      app.ps_preview_held!(recipe)
      app.apply_finished_jobs!(drain: false)
      app.recipe_run_state.not_nil!.counting.should_not be_nil
      app.ps_edit!(0, "Recipe: Move all of them")
      app.apply_finished_jobs!(drain: false)
      ps_ended!(app)
      ps_handles(app.db.path).should eq before
      app.recipe_panel_open?.should be_false
    end
  end

  # Predicted: the first ends, and the second's result is the one shown.
  it "ends the work when another preview starts" do
    ps_app(20) do |app, recipe, _, before|
      first = app.ps_preview_held!(recipe)
      app.recipe_preview!
      first.stopped?.should be_true
      ps_ended!(app)
      ps_handles(app.db.path).should eq before
      state = app.recipe_run_state.not_nil!
      state.counting.should be_nil
      state.foresight.last.passes.size.should eq 20
    end
  end

  it "ends the work when a run starts" do
    ps_app(20) do |app, recipe, _, before|
      app.ps_open!(recipe)
      app.spec_accept_recipe!.should be_true
      count = app.ps_preview_held!(recipe)
      app.recipe_step!
      count.stopped?.should be_true
      ps_ended!(app)
      ps_handles(app.db.path).should eq before
      app.recipe_run_state.not_nil!.foresight.should be_empty
    end
  end

  # Predicted: closing burl ends the work, and what the last frame showed
  # stays, since a screenshot's manifest is written after the window closed.
  it "ends the work when burl is closed, and changes nothing that is shown" do
    ps_app(20) do |app, recipe, _, before|
      count = app.ps_preview_held!(recipe)
      app.shutdown!
      count.stopped?.should be_true
      ps_ended!(app)
      ps_handles(app.db.path).should eq before
      app.recipe_run_state.not_nil!.counting.should be count
      app.recipe_panel_open?.should be_true
    end
  end

  it "ends the work when another notebook is opened" do
    ps_app(20) do |app, recipe, _, _|
      path = app.db.path
      count = app.ps_preview_held!(recipe)
      with_test_db do |other|
        elsewhere = other.path
        other.close
        app.open_database!(elsewhere)
        app.db.path.should eq elsewhere
        count.stopped?.should be_true
        ps_ended!(app)
        ps_handles(path).should eq 0
        app.db.close
      end
    end
  end

  # Predicted: the preview goes on while another note is open, and is there
  # when its own note is opened again. Then leaving drops it, as before.
  it "goes on when another note is opened" do
    ps_app(20) do |app, recipe, other, before|
      app.ps_open!(recipe)
      app.recipe_preview!
      app.ps_open!(other)
      app.apply_finished_jobs!(drain: true)
      app.recipe_runs_follow_selection!
      ps_handles(app.db.path).should eq before
      app.ps_open!(recipe)
      state = app.recipe_run_state.not_nil!
      state.foresight.last.passes.size.should eq 20
      state.panel.preview?.should be_true
      app.ps_open!(other)
      app.ps_open!(recipe)
      app.recipe_run_state.should be_nil
    end
  end

  # Predicted: 40 items would be a million million steps, so the work never
  # ends by itself; stopped while it doubles, it ends within a moment.
  it "ends the work of a verb that goes on with the rest twice" do
    ps_app(40, PS_TWICE) do |app, recipe, _, before|
      app.ps_open!(recipe)
      app.recipe_preview!
      app.recipe_panel_open?.should be_true
      count = app.recipe_run_state.not_nil!.counting.not_nil!
      deadline = Time.instant + 10.seconds
      until count.counts.values.sum(&.[0]) > 1000 || Time.instant > deadline
        count.drain
        sleep 1.millisecond
      end
      count.counts.values.sum(&.[0]).should be > 1000
      stopped = Time.instant
      app.recipe_close!
      ps_ended!(app)
      (Time.instant - stopped).should be < 2.seconds
      ps_handles(app.db.path).should eq before
    end
  end

  # Predicted: with its 4096 reports full and nobody taking them, the work
  # stands at its first item with its handle open; stopped, it ends there.
  # Before, it stood there until burl closed.
  it "ends work that waits for room for its reports" do
    ps_app(20) do |app, recipe, _, before|
      app.ps_open!(recipe)
      count = Burl::UI::RecipeCounting.new
      4096.times { count.report(Burl::UI::RecipeCounting::Report.new(2, 1, "", "task", [] of BurlRecipe::Run::Said)) }
      path, plan, text = app.db.path, app.ps_plan, app.ps_text
      sights = [] of Burl::Recipe::Run::Foresight
      made = sights.as(Array(Burl::Recipe::Run::Foresight)?)
      app.jobs.submit("ps-full") do
        got = Burl::UI::App.recipe_preview_job(path, plan, recipe, text, Time.local(2026, 12, 22), count)
        -> { made = got; nil }
      end
      deadline = Time.instant + 10.seconds
      until ps_handles(path) > before || Time.instant > deadline
        sleep 5.milliseconds
      end
      # Time to reach the full channel: planning 20 items takes a few ms.
      sleep 200.milliseconds
      app.jobs.busy?("ps-full").should be_true
      ps_handles(path).should be > before
      count.stop!
      app.jobs.drain(10.seconds)
      made.should be_nil
      ps_handles(path).should eq before
    end
  end

  # Predicted: one stopped before its turn came opens no handle.
  it "does not start work that was stopped while it waited its turn" do
    ps_app(20) do |app, recipe, _, before|
      app.ps_open!(recipe)
      count = Burl::UI::RecipeCounting.new
      count.stop!
      Burl::UI::App.recipe_preview_job("/nowhere.burl", app.ps_plan, recipe, app.ps_text, Time.local(2026, 12, 22), count).should be_nil
      ps_handles(app.db.path).should eq before
    end
  end
end

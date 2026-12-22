require "./spec_helper"
require "./support/app_helpers"

# Plan 430, SLICE ACCEPTOFF (Paul, 2026-12-21: "Lets disable it for now"):
# a recipe runs and steps with no read and accept. A schedule still needs
# one until its own rule is built, so a scheduled recipe keeps the button.
# Each `ao_` helper is this file's own: every ui spec compiles into one
# binary.
class Burl::UI::App
  def ao_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def ao_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def ao_panel : RecipePanel?
    recipe_run_state.try(&.panel)
  end

  def ao_status : String?
    @link_status
  end

  def ao_look! : Nil
    detect_external_change!
  end

  def ao_mark(line : Int32) : String?
    recipe_run_mark_name(line)
  end
end

private AO_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# The app on "Tidy", never accepted, its body loaded.
private def ao_app(db : Burl::Database, notes : Burl::Notes, body : String) : {Burl::UI::App, Burl::Note}
  recipe = notes.create(nil, "Tidy", body, format: "recipe")
  notes.create(nil, "Archive both", AO_VERB, format: "recipe")
  {"X", "Y", "Z"}.each { |title| notes.create(nil, title) }
  db.save
  app = Burl::UI::App.new(notes, db)
  app.ao_window!
  app.ao_load!(recipe.id)
  {app, recipe}
end

private def ao_title?(notes : Burl::Notes, title : String) : Bool
  notes.all.any? { |n| n.title == title }
end

describe "Plan 430, ACCEPTOFF: a recipe runs with no read and accept" do
  # Predicted: nothing dimmed, no words on the right, and run writes.
  # Nothing is accepted by it.
  it "runs a recipe that was never accepted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, recipe = ao_app(db, notes, "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"")
      right = app.recipe_run_bar_parts[2]
      right.should eq ""
      app.recipe_unaccepted_status?(right).should be_false
      app.recipe_run_dimmed?("recipe-run", right).should be_false
      app.recipe_run_dimmed?("recipe-step", right).should be_false
      app.recipe_bar_act!("recipe-run")
      app.ao_panel.should eq Burl::UI::App::RecipePanel::Steps
      ao_title?(notes, "Z2").should be_true
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
    end
  end

  # Predicted: step through writes its first step and pauses.
  it "steps through a recipe that was never accepted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = ao_app(db, notes, "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"\n  Archive [[X]]")
      app.recipe_bar_act!("recipe-step")
      app.recipe_run_state.not_nil!.run.not_nil!.status.paused?.should be_true
      ao_title?(notes, "Z2").should be_true
      notes.all.find! { |n| n.title == "X" }.archived?.should be_false
    end
  end

  # Predicted: accepted, then its verb note edited: no amber mark, no
  # words, and it runs.
  it "neither marks nor stops on a verb note changed after an acceptance" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, recipe = ao_app(db, notes, "Recipe: Tidy\n  Archive both [[X]] and [[Y]]")
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
      verb = notes.all.find! { |n| n.title == "Archive both" }
      notes.set_body(verb.id, AO_VERB + "\n  # tidier")
      app.recipe_changed_verb.should eq({verb.id, 2}) # the fixture fired
      app.recipe_run_bar_parts[2].should eq ""
      app.ao_mark(2).should be_nil
      app.recipe_bar_act!("recipe-run")
      notes.all.find! { |n| n.title == "Y" }.archived?.should be_true
    end
  end

  # Predicted: a problem still stops it, with today's words.
  it "still runs nothing while the recipe has a problem" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = ao_app(db, notes, "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"\n  Frobnicate [[X]]")
      app.recipe_bar_act!("recipe-run")
      app.ao_status.should eq "1 problem: nothing runs until they are fixed."
      ao_title?(notes, "Z2").should be_false
    end
  end

  # Predicted: a Schedule: line keeps read and accept on the bar, for the
  # schedule alone: run is live, and accepting gives the schedule's words.
  it "keeps read and accept for a recipe with a Schedule: line, run undimmed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = ao_app(db, notes, "Recipe: Tidy\n  Schedule: every day at 07:00\n  Rename [[Z]] to \"Z2\"")
      right = app.recipe_run_bar_parts[2]
      right.should eq "schedule not accepted"
      app.recipe_unaccepted_status?(right).should be_true
      app.recipe_run_dimmed?("recipe-run", right).should be_false
      app.recipe_accept!
      app.recipe_unaccepted_status?(app.recipe_run_bar_parts[2]).should be_false
      app.recipe_bar_act!("recipe-run")
      ao_title?(notes, "Z2").should be_true
    end
  end

  # Predicted: a scheduled recipe in Archive never runs on its schedule, so
  # there is nothing to accept and the bar says nothing.
  it "offers no read and accept for a scheduled recipe in Archive" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, recipe = ao_app(db, notes, "Recipe: Tidy\n  Schedule: every day at 07:00\n  Rename [[Z]] to \"Z2\"")
      app.recipe_run_bar_parts[2].should eq "schedule not accepted" # the fixture fired
      notes.set_archived(recipe.id, true)
      app.recipe_run_bar_parts[2].should eq ""
    end
  end

  # Predicted: so does an unticked todo.txt line with a due: date that
  # links it; a ticked one, or one with no date, does not. The answer kept
  # for the frame follows the todo.txt note's own edits.
  it "keeps read and accept for a recipe a todo.txt line schedules" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = ao_app(db, notes, "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"")
      todo = notes.create(nil, "Todo", "Run [[Tidy]]\nx 2099-01-04 Run [[Tidy]] due:2099-01-04", format: "todotxt")
      app.recipe_run_bar_parts[2].should eq ""
      notes.set_body(todo.id, "Run [[Tidy]] due:2099-01-05")
      app.recipe_run_bar_parts[2].should eq "schedule not accepted"
    end
  end

  # Predicted: another process adds the todo.txt line and then ticks it, the
  # recipe itself untouched. The kept answer follows at the next look at the
  # file, both ways (burl-coordinator, 2026-12-21).
  it "follows a todo.txt line another process writes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = ao_app(db, notes, "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"")
      todo = notes.create(nil, "Todo", "Call Mom", format: "todotxt")
      app.ao_look!
      app.recipe_run_bar_parts[2].should eq ""
      other = Burl::Database.open(db.path)
      begin
        theirs = Burl::Notes.new(other.db)
        theirs.set_body(todo.id, "Run [[Tidy]] due:2099-01-05")
        app.ao_look!
        app.recipe_run_bar_parts[2].should eq "schedule not accepted"
        theirs.set_body(todo.id, "x 2099-01-05 Run [[Tidy]] due:2099-01-05")
        app.ao_look!
        app.recipe_run_bar_parts[2].should eq ""
      ensure
        other.close
      end
    end
  end
end

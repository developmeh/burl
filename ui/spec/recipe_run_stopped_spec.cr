require "./spec_helper"
require "./support/app_helpers"

# A step that raises leaves its run paused, and the footer's line about it is
# gone at the next action, so the panel keeps it under the step (note 3196).

# A step that raises what no one expects, when a run is told to.
class BurlRecipe::Run
  property? rst_fail = false

  private def execute(record : Record) : Nil
    raise "injected" if rst_fail?
    previous_def
  end
end

class Burl::UI::App
  # Every `rst_` name is this file's own.
  def rst_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def rst_fail!(on : Bool) : Nil
    recipe_run_state.not_nil!.run.not_nil!.rst_fail = on
  end

  def rst_act(name : String) : Nil
    self.action_failure_io = IO::Memory.new
    @actions[name].call
  end

  def rst_steps : Array(String)
    recipe_step_lines(recipe_run_state.not_nil!.run.not_nil!).map(&.[0].strip)
  end
end

RST_RECIPE = "Recipe: File them\n  Tasks of [[Inbox]] as all\n  Make each all\n\n" \
             "Verb: Make each {tasks: tasks}\n  Doc: Makes the first, then the rest.\n  tasks: the tasks\n" \
             "  Decompose tasks as task and others\n  Make markdown note \"{task}\" under [[Box]]\n  Make each others\n\n" \
             "Verb: Make each {tasks: no tasks}\n  Doc: Nothing is left.\n  tasks: the tasks"

describe "a run stopped by a step that raised" do
  it "says the footer's line under the step it paused before, until it goes on" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", "One\nTwo", format: "todotxt")
      notes.create(nil, "Box")
      recipe = notes.create(nil, "File them", RST_RECIPE, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.rst_open!(recipe.id)
      app.spec_accept_recipe!.should be_true # accepted, so a step by hand starts the run
      app.rst_act("recipe-step")
      app.rst_fail!(true)
      app.rst_act("recipe-run")
      said = Burl::UI::Footer.action_failed("recipe-run")
      app.rst_steps.should contain(said)
      app.rst_fail!(false)
      app.rst_act("recipe-run")
      app.rst_steps.should_not contain(said)
    end
  end
end

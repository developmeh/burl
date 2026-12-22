require "./spec_helper"
require "./support/app_helpers"

# Plan 430, SLICE READSTEP (note 2847; frame readstep-01):
# a step that only reads says what it gives in step-through, not that a
# write had nothing left to do. Every `ro_` helper is this file's own:
# every ui spec compiles into one binary.
class Burl::UI::App
  def ro_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_accept!
    recipe_accept_confirm!
  end

  def ro_steps : Array(String)
    recipe_step_lines(recipe_run_state.not_nil!.run.not_nil!).map(&.[0])
  end

  def ro_detail : Array(String)
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
  end
end

# The app on a recipe of `steps`, from its line 2, accepted, with an Inbox
# of three open tasks, two of them +home.
private def ro_app(db : Burl::Database, notes : Burl::Notes, steps : Array(String)) : Burl::UI::App
  notes.create(nil, "Inbox", "Buy stamps +home\nCall plumber +home\nRead a book +fun", format: "todotxt")
  recipe = notes.create(nil, "Plan", "Recipe: Plan\n#{steps.join('\n') { |step| "  #{step}" }}", format: "recipe")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.ro_open!(recipe.id)
  app
end

describe "Plan 430 READSTEP, a step that only reads" do
  # AC 1, frame readstep-01: the words a preview gives the same step.
  it "says what a reading step gives, paused after it with another read next" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), [%(Tasks of [[Inbox]] as inbox), %(Tasks of inbox with project "home" as home),
                                                %(Tasks of inbox with project "garden" as garden), %(Tasks of inbox as again)])
      2.times { app.recipe_step! }
      app.ro_steps[1].should eq("ok  line 3  Tasks of  2 tasks") # the fixture: line 3 found two
      app.ro_detail.last.should eq("gives 2 tasks: Buy stamps +home, Call plumber +home")
      app.recipe_step!
      app.ro_steps[2].should eq("ok  line 4  Tasks of  0 tasks")
      app.ro_detail.last.should eq("gives 0 tasks")
      # The last step reads too, so the finished run says the same.
      app.recipe_step!
      app.ro_detail.last.should eq("gives 3 tasks: Buy stamps +home, Call plumber +home, Read a book +fun")
    end
  end

  # A split binds its parts, not what it read, so the run keeps what it
  # read: the words are the preview's for the same step.
  it "says what a split read, which no one name holds" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), [%(Tasks of [[Inbox]] as inbox), "Decompose inbox as first and others", %(Tasks of others as rest)])
      gives = "gives 3 tasks: Buy stamps +home, Call plumber +home, Read a book +fun"
      app.recipe_preview!
      lines = app.recipe_preview_lines(app.recipe_run_state.not_nil!).map(&.[1])
      lines[lines.index!("line 3   Decompose") + 1].should eq(gives)
      2.times { app.recipe_step! }
      app.ro_steps[1].should start_with("ok  line 3  Decompose")
      app.ro_detail.last.should eq(gives)
    end
  end
end

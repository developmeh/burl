require "./spec_helper"
require "./support/app_helpers"

# A list call holds the window until it ends, so the window first shows that
# the recipe is running and starts the list only after that frame was on
# screen (note 2897, unit 4). Each example says what was predicted. Every
# `rs_` helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def rs_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # The frame loop's order, without a window: the start, then the draw, then
  # the swap.
  def rs_start! : Nil
    recipe_start_shown_list!
  end

  def rs_draw! : Nil
    recipe_frame_drawn!
  end

  def rs_swap!(minimized : Bool = false) : Nil
    recipe_frame_shown!(minimized)
  end

  def rs_bar : {String, Array(String), String}
    label, buttons, right = recipe_run_bar_parts
    {label, buttons.map(&.[0]), right.split("  .  ").first}
  end

  def rs_steps : Array(String)
    recipe_step_lines(recipe_run_state.not_nil!.run.not_nil!).map(&.[0].strip)
  end

  def rs_run_status : String
    recipe_run_state.not_nil!.run.not_nil!.status.to_s
  end

  # The right column, as one string.
  def rs_detail : String
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0]).join("\n")
  end

  # Changes the recipe's last step on screen.
  def rs_type! : Nil
    row = (0...@body_editor.line_count).find! { |i| @body_editor.line(i).includes?(%("After")) }
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).index!("After")))
    @body_editor.insert_text("Later ")
  end
end

RS_LIST = "  Tasks of [[Inbox]] as all\n  Make each all\n  Add text \"After\" to [[Log]]"
RS_VERB = "\n\nVerb: Make {task: task}\n  Doc: Makes one note.\n  task: the task\n  Make markdown note \"{task}\" under [[Box]]\n\n" \
          "Verb: Make each {tasks: tasks}\n  Doc: Makes the first, then the rest.\n  tasks: the tasks\n" \
          "  Decompose tasks as task and others\n  Make task\n  Make each others\n\n" \
          "Verb: Make each {tasks: no tasks}\n  Doc: Nothing is left.\n  tasks: the tasks\n\n" \
          "Verb: Make all of {note: note}\n  Doc: Makes a note for each task of it.\n  note: the note\n" \
          "  Tasks of note as found\n  Make each found"

# A notebook with two tasks and a recipe with `steps`, open. Yields the app
# and what the notes under Box are called.
private def rs_app(steps : String = RS_LIST, conditions : String = "", &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", "One\nTwo", format: "todotxt")
    notes.create(nil, "Later", "Three", format: "todotxt")
    box = notes.create(nil, "Box").id
    log = notes.create(nil, "Log", "Start", format: "markdown").id
    recipe = notes.create(nil, "File them", "Recipe: File them\n#{conditions}#{steps}#{RS_VERB}", format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.rs_open!(recipe.id)
    app.spec_accept_recipe!.should be_true
    yield app, -> { notes.children(box).map(&.title) }, -> { notes.find(log).not_nil!.body }
  end
end

describe "a list call, shown before it starts" do
  # Predicted: nothing is made at the click, nor after a frame that was drawn
  # and is not on screen yet. After it was, both notes and the step after.
  it "starts once the frame that says so was on screen" do
    rs_app do |app, made, log|
      app.recipe_run!
      app.rs_start!
      made.call.should be_empty
      app.rs_draw!
      app.rs_start!
      made.call.should be_empty
      app.rs_swap!
      made.call.should be_empty
      app.rs_start!
      made.call.should eq(["One", "Two"])
      log.call.should contain("After")
      app.rs_run_status.should eq("Done")
    end
  end

  # Predicted: a swap with nothing drawn, as a quiet pass makes, is no frame.
  it "does not count a pass that drew nothing" do
    rs_app do |app, made, _|
      app.recipe_run!
      app.rs_swap!
      app.rs_start!
      made.call.should be_empty
    end
  end

  # Predicted: a minimized window never draws, so the list starts all the same.
  it "does not wait for a window that is minimized" do
    rs_app do |app, made, _|
      app.recipe_run!
      app.rs_swap!(minimized: true)
      app.rs_start!
      made.call.should eq(["One", "Two"])
    end
  end

  # Predicted: the first step has run, the list's row says running, and there
  # is no stop, nor any other button. Then the ordinary end.
  it "says that it is running, with no stop" do
    rs_app do |app, _, _|
      app.recipe_run!
      app.rs_bar.should eq({"run", [] of String, "running"})
      app.rs_steps.count(&.ends_with?("running")).should eq(1)
      app.rs_steps.find!(&.ends_with?("running")).should start_with(">  line 3")
      app.footer_file_details.should start_with("Running File them")
      app.rs_draw!
      app.rs_swap!
      app.rs_start!
      app.rs_bar.should eq({"run", ["undo this run", "close"], "done"})
      app.footer_file_details.should_not contain("Running")
    end
  end

  # Predicted: each list has its own frame, so the first one's note is there
  # before the second starts.
  it "shows each list before it starts" do
    rs_app("  Tasks of [[Inbox]] as all\n  Make each all\n  Tasks of [[Later]] as again\n  Make each again") do |app, made, _|
      app.recipe_run!
      app.rs_draw!
      app.rs_swap!
      app.rs_start!
      made.call.size.should eq(2)
      app.rs_steps.find!(&.ends_with?("running")).should start_with(">  line 5")
      app.rs_draw!
      app.rs_swap!
      app.rs_start!
      made.call.size.should eq(3)
      app.rs_run_status.should eq("Done")
    end
  end

  # Predicted: no list, no wait.
  it "runs a recipe without a list at once" do
    rs_app("  Add text \"After\" to [[Log]]") do |app, _, log|
      app.recipe_run!
      log.call.should contain("After")
      app.rs_run_status.should eq("Done")
    end
  end

  # Predicted: the reading step runs at once. The list waits for its frame,
  # and the step after it is not run.
  it "steps over the list in the same way" do
    rs_app do |app, made, log|
      app.recipe_step!
      app.rs_run_status.should eq("Paused")
      app.rs_bar[1].should contain("stop")
      app.recipe_step!
      app.rs_bar.should eq({"run", [] of String, "running"})
      made.call.should be_empty
      app.rs_draw!
      app.rs_swap!
      app.rs_start!
      made.call.should eq(["One", "Two"])
      log.call.should eq("Start")
      app.rs_run_status.should eq("Paused")
    end
  end

  # Predicted (no button is there then): paused before the list, NEXT says
  # what step and step into do. While the list starts it says neither. A
  # verb's call is headed NOW then; burl's own list step has no heading.
  {"a verb's list call"       => {RS_LIST, "NEXT"},
   "a verb with a list in it" => {"  Tasks of [[Inbox]] as all\n  Make all of [[Inbox]]", "NEXT"},
   "burl's own list step"     => {"  Tasks of [[Inbox]] as all\n  Move all to [[Later]]", nil},
   "burl's own step for rows" => {"  Tasks of [[Inbox]] as all\n  Make note \"{name}\" under [[Box]] from template [[Log]] with:\n    | name |\n    | Ana  |\n    | Ben  |", nil}}.each do |name, (steps, heading)|
    it "names no step button while #{name} starts" do
      rs_app(steps) do |app, _, _|
        app.recipe_step!
        app.rs_detail.should contain("step into")
        app.rs_detail.lines.should contain(heading) if heading
        app.recipe_step!
        app.rs_bar[2].should eq("running")
        app.rs_detail.should_not contain("step runs")
        app.rs_detail.should_not contain("step into")
        app.rs_detail.lines.should_not contain("NEXT")
        app.rs_detail.lines.should contain("NOW") if heading
      end
    end
  end

  # Predicted: a recipe changed in that frame stays paused before the list,
  # as any paused run that was edited does, with stop to end it.
  it "does not start when the recipe changed meanwhile" do
    rs_app do |app, made, _|
      app.recipe_run!
      app.rs_draw!
      app.rs_swap!
      app.rs_type!
      app.rs_start!
      made.call.should be_empty
      app.rs_run_status.should eq("Paused")
      app.rs_bar[1].should contain("stop")
    end
  end

  # Predicted: a condition that skips the run is checked first, so nothing
  # says running.
  it "checks the conditions before it says running" do
    rs_app(conditions: "  Only if [[Inbox]] has 5 open tasks\n") do |app, made, _|
      app.recipe_run!
      app.rs_run_status.should eq("Skipped")
      app.rs_bar[2].should eq("skipped")
      made.call.should be_empty
    end
  end
end

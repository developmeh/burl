require "./spec_helper"
require "./support/app_helpers"

# A list that only changes lines is worked out off the window, a slice each
# frame, and lands when it ends (note 2897 unit 4). Every `rw_` helper is
# this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def rw_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # A click, the frame that says it runs, on screen, and the start.
  def rw_start! : Nil
    recipe_run!
    recipe_frame_drawn!
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end

  # One frame's turn with no time to spare: one item.
  def rw_turn! : Nil
    recipe_turn!(Time::Span.zero)
  end

  def rw_steps : Array(String)
    recipe_step_lines(recipe_run_state.not_nil!.run.not_nil!).map(&.[0].strip)
  end

  def rw_probe! : Nil
    drain_queue!
  end

  def rw_working? : Bool
    recipe_working?
  end

  def rw_status : String
    recipe_run_state.not_nil!.run.not_nil!.status.to_s
  end

  def rw_buttons : Array(String)
    recipe_run_bar_parts[1].map(&.[0])
  end

  def rw_footer : String?
    recipe_running_text
  end
end

private RW_RECIPE = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n" \
                    "  Move home to [[Today]]\n  Add text \"After\" to [[Log]]"

# A notebook with three home tasks and the recipe, open.
private def rw_app(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox = notes.create(nil, "Inbox", "One +home\nTwo +home\nThree +home", format: "todotxt").id
    today = notes.create(nil, "Today", "Walk +health", format: "todotxt").id
    log = notes.create(nil, "Log", "Start", format: "markdown").id
    recipe = notes.create(nil, "R", RW_RECIPE, format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.rw_open!(recipe.id)
    body = ->(id : Int64) { notes.find(id).not_nil!.body }
    yield app, -> { {body.call(inbox), body.call(today), body.call(log)} }, notes, inbox
  end
end

private RW_BEFORE = {"One +home\nTwo +home\nThree +home", "Walk +health", "Start"}

private def rw_finish(app : Burl::UI::App) : Int32
  turns = 0
  while app.rw_working?
    app.rw_turn!
    turns += 1
    raise "the list never ended" if turns > 20
  end
  turns
end

describe "a list worked out off the window, in the window" do
  # Predicted: nothing is written while it runs, the bar offers stop and the
  # footer counts; then the list and the step after it are.
  it "lands when it ends, and the run goes on" do
    rw_app do |app, bodies|
      app.rw_start!
      app.rw_working?.should be_true
      app.rw_turn!
      bodies.call.should eq(RW_BEFORE)
      app.rw_buttons.should eq(["stop"])
      app.rw_footer.should eq("Running R: 1 of 3")
      app.rw_steps.should contain(">  line 3  Move, 1 of 3")
      app.rw_steps.join(' ').should_not contain("written")
      rw_finish(app)
      bodies.call.should eq({"", "Walk +health\nOne +home\nTwo +home\nThree +home", "Start\nAfter"})
      app.rw_status.should eq("Done")
      app.rw_footer.should be_nil
    end
  end

  # Predicted: an edit made while the list runs waits for it, and lands just
  # before the list does, so the task moves with what was typed.
  it "keeps an edit waiting, and moves what was typed" do
    rw_app do |app, bodies, notes, inbox|
      app.rw_start!
      app.rw_turn!
      base = notes.blocks.of(inbox)
      typed = base.map { |b| {b.stable_id.as(String?), b.text.sub("Two", "Second")} }
      expect_raises(Burl::Queued) { notes.merge_body_lines(inbox, typed, base, Burl::Blocks::Side::Mine) }
      bodies.call.should eq(RW_BEFORE)
      app.rw_probe!
      app.queue_count_line.should eq("1 edit waits for the recipe")
      rw_finish(app)
      app.queue_count_line.should be_nil
      bodies.call[0].should eq("")
      bodies.call[1].should eq("Walk +health\nOne +home\nSecond +home\nThree +home")
    end
  end

  # Predicted: stop ends it between two items; the list wrote nothing and the
  # step after it does not run.
  it "writes nothing once stopped" do
    rw_app do |app, bodies|
      app.rw_start!
      app.rw_turn!
      app.recipe_stop!
      app.rw_working?.should be_false
      bodies.call.should eq(RW_BEFORE)
      app.rw_status.should eq("Stopped")
    end
  end
end

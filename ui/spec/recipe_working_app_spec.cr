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
  def rw_shown! : Nil
    recipe_run!
    recipe_frame_drawn!
  end

  # Run, then loop passes of a minimized window: no frame is ever drawn.
  def rw_shown_minimized! : Nil
    recipe_run!
    recipe_frame_shown!(true)
    recipe_start_shown_list!
  end

  def rw_begin! : Nil
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end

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

  # As a click on a note in the tree, then the frame's follow-up.
  def rw_goto(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_runs_follow_selection!
  end

  def rw_any_working? : Bool
    !@recipe_kept.working.empty?
  end

  # A keystroke the autosave has not taken yet.
  def rw_type_unsaved(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def rw_say(line : String) : Nil
    say_status!(line)
  end

  # As the footer draws its line, then a press on it.
  def rw_press_line : Bool
    y = footer_y + 4
    footer_file_drawn(RaylibCompose::Rect.new(100, y, 200, 16))
    footer_target_clicked!(150, y + 2)
  end

  # The worker of the one list being worked out.
  def rw_worker : Burl::Recipe::Working
    @recipe_kept.working.each_value.first.working
  end

  def rw_has_run? : Bool
    !recipe_run_state.try(&.run).nil?
  end

  # A line added to note `id` while its write has to wait.
  def rw_add_waiting(id : Int64, line : String) : Nil
    @notes.append_body(id, line)
  rescue ex : Burl::Queued
    note_queued!(ex)
  end

  def rw_undo! : Nil
    @actions["undo"].call
  end

  def rw_remove_file! : Nil
    remove_attachment(0)
  end

  def rw_delete! : Nil
    delete_selected_guarded!
    confirm_delete!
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

  def rw_open_note : Int64?
    @body_note_id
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
    app.spec_accept_recipe!.should be_true
    db.save # the accept is on disk before any example starts a list
    body = ->(id : Int64) { notes.find(id).not_nil!.body }
    begin
      yield app, -> { {body.call(inbox), body.call(today), body.call(log)} }, notes, inbox
    ensure
      app.close_database!
    end
  end
end

private RW_BEFORE = {"One +home\nTwo +home\nThree +home", "Walk +health", "Start"}

private def rw_drain(app : Burl::UI::App) : Nil
  20.times do
    break unless app.rw_any_working?
    app.rw_turn!
  end
  app.rw_any_working?.should be_false
end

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
      app.rw_footer.should eq("Running R, 1 of 3")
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

  # Predicted: a switch of note changes nothing about the run. Back on the
  # recipe its panel and stop are there; it lands and goes on while another
  # note is open, and one undo takes it all back.
  it "goes on, and ends, under other notes" do
    rw_app do |app, bodies, notes, inbox|
      recipe = notes.all.find! { |n| n.title == "R" }.id
      log = notes.all.find! { |n| n.title == "Log" }.id
      app.rw_start!
      app.rw_turn!
      app.rw_goto(inbox)
      app.rw_turn!
      app.rw_goto(log)
      app.rw_goto(recipe)
      app.rw_buttons.should eq(["stop"])
      app.rw_footer.should eq("Running R, 2 of 3")
      app.rw_goto(log)
      rw_drain(app)
      bodies.call.should eq({"", "Walk +health\nOne +home\nTwo +home\nThree +home", "Start\nAfter"})
      app.rw_goto(recipe)
      app.rw_status.should eq("Done")
      app.rw_undo!
      bodies.call.should eq(RW_BEFORE)
    end
  end

  # Predicted: the footer's line opens the recipe, with stop, while its list
  # runs, and says once that it ran, as a link too. A line about anything
  # else is no link.
  it "links the footer's line to the recipe" do
    rw_app do |app, _, notes, inbox|
      recipe = notes.all.find! { |n| n.title == "R" }.id
      app.rw_start!
      app.rw_turn!
      app.rw_goto(inbox)
      app.rw_press_line.should be_true
      app.rw_open_note.should eq(recipe)
      app.rw_buttons.should eq(["stop"])
      app.rw_goto(inbox)
      rw_drain(app)
      app.footer_file_details.should eq("Ran R")
      app.rw_press_line.should be_true
      app.rw_open_note.should eq(recipe)
      app.rw_say("Something else")
      app.rw_press_line.should be_false
    end
  end

  # Predicted: a file cannot wait in the queue, so the footer says when it
  # can be added, and nothing is attached (REVIEW 2917 Q3, frame rq-04). So
  # for another change that cannot wait. Once the recipe ends, both go in.
  it "says when a file or another change can be made" do
    rw_app do |app, _, notes, inbox|
      file = File.tempfile("rw", ".txt") { |io| io << "x" }
      begin
        app.rw_goto(inbox)
        other = File.tempfile("rw2", ".txt") { |io| io << "y" }
        app.attach_file!(other.path)
        other.delete
        recipe = notes.all.find! { |n| n.title == "R" }.id
        app.rw_goto(recipe)
        app.rw_start!
        app.rw_turn!
        app.rw_goto(inbox)
        app.drop_file!(file.path)
        app.footer_file_details.should eq("You can add a file when R has ended.")
        app.rw_say("")
        app.attach_file!(file.path)
        app.footer_file_details.should eq("You can add a file when R has ended.")
        app.rw_say("")
        app.rw_remove_file!
        app.footer_file_details.should eq("You can make that change when R has ended.")
        notes.attachments.list(inbox).size.should eq(1)
        rw_drain(app)
        app.rw_goto(inbox)
        other = File.tempfile("rw2", ".txt") { |io| io << "y" }
        app.attach_file!(other.path)
        other.delete
        notes.attachments.list(inbox).size.should eq(2)
      ensure
        file.delete
      end
    end
  end

  # Predicted: run, pressed again while the list runs, does nothing: one
  # worker, its count unmoved, and the tasks move once.
  it "takes no second run while one works" do
    rw_app do |app, bodies|
      app.rw_start!
      app.rw_turn!
      worker = app.rw_worker
      app.rw_start!
      app.rw_worker.should be(worker)
      app.rw_footer.should eq("Running R, 1 of 3")
      rw_drain(app)
      bodies.call[1].should eq("Walk +health\nOne +home\nTwo +home\nThree +home")
    end
  end

  # Predicted: stop ends the worker itself, not only the window's hold on it.
  it "ends the worker when stopped" do
    rw_app do |app|
      app.rw_start!
      app.rw_turn!
      worker = app.rw_worker
      app.recipe_stop!
      worker.finished?.should be_true
    end
  end

  # Predicted: a landing that is not allowed leaves no run behind, whose rows
  # would read as written.
  it "drops the run when the landing is not allowed" do
    rw_app do |app, bodies, notes|
      recipe = notes.all.find! { |n| n.title == "R" }.id
      app.rw_start!
      app.rw_turn!
      app.rw_add_waiting(recipe, "  Add text \"More\" to [[Log]]")
      rw_drain(app)
      app.footer_file_details.should eq("The recipe, or a verb note it calls, changed while it ran, so nothing was written.")
      app.rw_has_run?.should be_false
      bodies.call.should eq(RW_BEFORE)
    end
  end

  # Predicted: a minimized window draws nothing. The list still starts, goes
  # on by the loop's passes alone and lands, and the loop does not nap
  # between them.
  it "goes on with the window minimized" do
    rw_app do |app, bodies|
      app.recipe_nap(250.milliseconds).should eq(250.milliseconds)
      app.rw_shown_minimized!
      app.rw_any_working?.should be_true
      app.recipe_nap(250.milliseconds).should eq(1.millisecond)
      200.times do
        break unless app.rw_any_working?
        app.apply_finished_jobs!(drain: false)
      end
      app.recipe_nap(250.milliseconds).should eq(250.milliseconds)
      bodies.call[2].should eq("Start\nAfter")
    end
  end

  # Predicted: a switch between the click and the list's first turn does not
  # lose the run.
  it "starts its list under another note" do
    rw_app do |app, bodies, _, inbox|
      app.rw_shown!
      app.rw_goto(inbox)
      app.rw_begin!
      app.rw_any_working?.should be_true
      rw_drain(app)
      bodies.call[2].should eq("Start\nAfter")
    end
  end

  # Predicted: typing the autosave has not taken yet is taken before the
  # list lands, and the task moves with it.
  it "takes what was typed and not yet saved before it lands" do
    rw_app do |app, bodies, _, inbox|
      app.rw_start!
      app.rw_turn!
      app.rw_goto(inbox)
      app.rw_type_unsaved("New ")
      rw_drain(app)
      bodies.call[0].should eq("")
      bodies.call[1].should eq("Walk +health\nNew One +home\nTwo +home\nThree +home")
    end
  end

  # Predicted: deleting the open note the list reads writes nothing of the
  # recipe: its tasks are gone from where it picked them.
  it "writes nothing when a note it reads is deleted" do
    rw_app do |app, bodies, _, inbox|
      app.rw_start!
      app.rw_turn!
      app.rw_goto(inbox)
      app.rw_delete!
      rw_drain(app)
      bodies.call[1].should eq("Walk +health")
      bodies.call[2].should eq("Start")
    end
  end

  # Predicted: deleting the recipe itself stops it.
  it "writes nothing when the recipe is deleted" do
    rw_app do |app, bodies|
      app.rw_start!
      app.rw_turn!
      app.rw_delete!
      rw_drain(app)
      bodies.call.should eq(RW_BEFORE)
    end
  end

  # Predicted: closing ends the run unwritten, and leaves no hold.
  it "writes nothing when the window closes" do
    rw_app do |app, bodies|
      app.rw_start!
      app.rw_turn!
      app.shutdown!
      app.rw_any_working?.should be_false
      bodies.call.should eq(RW_BEFORE)
    end
  end

  # Predicted: another notebook ends the run unwritten, and its writes go
  # straight in.
  it "writes nothing when another notebook is opened" do
    rw_app do |app, bodies|
      first = app.db.path
      app.rw_start!
      app.rw_turn!
      with_test_db do |other|
        Burl::Notes.new(other.db).create(nil, "Elsewhere", "x", format: "markdown")
        other.save
        app.open_database!(other.path)
        app.rw_any_working?.should be_false
        app.queue_count_line.should be_nil
        app.open_database!(first)
        app.rw_any_working?.should be_false
      end
      bodies.call.should eq(RW_BEFORE)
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

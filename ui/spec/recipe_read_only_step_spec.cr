require "./spec_helper"
require "./support/app_helpers"

# Plan 430, SLICE READSTEP (note 2847; frames readstep-01 and -02):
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

  def ro_preview : Array(String)
    recipe_preview!
    recipe_preview_lines(recipe_run_state.not_nil!).map(&.[1])
  end

  def ro_detail : Array(String)
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
  end
end

private RO_NOTHING = "nothing to do: it was already done"
private RO_READS   = "only reads"

private RO_LOOK = "Verb: Look over {n: note}\n  Doc: Reads a note's tasks.\n  n: the note\n" \
                  "  Tasks of n with status \"open\" as open\n  Tasks of open with project \"home\" as home"

private RO_CHECK = "Verb: Check {ts: tasks}\n  Doc: Reads some tasks.\n  ts: the tasks\n" \
                   "  Tasks of ts with project \"home\" as home"

# Goes through a list one task at a time, and writes nothing for any.
private RO_EACH = "Verb: Check each {t: task}\n  Doc: Reads one task.\n  t: the task\n" \
                  "  Destructure t as words and due\n\n" \
                  "Verb: Check each {ts: tasks}\n  Doc: Reads the first, then the rest.\n  ts: the tasks\n" \
                  "  Decompose ts as t and others\n  Check each t\n  Check each others\n\n" \
                  "Verb: Check each {ts: no tasks}\n  Doc: Nothing is left.\n  ts: the tasks"

# Reads, then renames the note to the title it already has.
private RO_KEEP = "Verb: Keep {n: note}\n  Doc: Names a note Inbox.\n  n: the note\n" \
                  "  Tasks of n as all\n  Rename n to \"Inbox\""

# Reads, then moves the tasks it found, which may be none.
private RO_SWEEP = "Verb: Sweep garden {n: note}\n  Doc: Moves garden tasks to Today.\n  n: the note\n" \
                   "  Tasks of n with project \"garden\" as garden\n  Move garden to [[Today]]"

private RO_ROWS = "Verb: Look at {rs: rows}\n  Doc: Reads some rows.\n  rs: the rows\n" \
                  "  Decompose rs as r and others"

# The app on a recipe of `steps`, from its line 2, accepted, with an Inbox
# of three open tasks, two of them +home. `bound` gives the links to it their
# ids, as a saved note has them: unbound, a rename to its own title still
# writes them in.
private def ro_app(db : Burl::Database, notes : Burl::Notes, steps : Array(String),
                   bound : Bool = false) : Burl::UI::App
  {"Look over" => RO_LOOK, "Check" => RO_CHECK, "Check each" => RO_EACH, "Keep" => RO_KEEP,
   "Sweep garden" => RO_SWEEP, "Look at" => RO_ROWS}.each do |title, body|
    notes.create(nil, title, body, format: "recipe")
  end
  notes.create(nil, "Inbox", "Buy stamps +home\nCall plumber +home\nRead a book +fun", format: "todotxt")
  notes.create(nil, "Today", "Walk +health", format: "todotxt")
  notes.create(nil, "Calls", "## Calls {table}\n| Task | Date |\n|---|---|\n| Call the bank | 2026-12-08 |\n| Call the vet | 2026-12-09 |", format: "markdown")
  recipe = notes.create(nil, "Plan", "Recipe: Plan\n#{steps.join('\n') { |step| "  #{step}" }}", format: "recipe")
  notes.bind_referrers!("Inbox") if bound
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

  # A list of notes: the notes it passed over are counted after it ran as
  # in its preview, since the words are the preview's (AC 1).
  it "counts the notes a step passed over, after it runs as in its preview" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "Todo", body: "Call", format: "todotxt")
      notes.create(box.id, "Raw", body: "Call", format: "plain")
      app = ro_app(db, notes, ["Notes of [[Box]] as pages", "Tasks of pages as all"])
      gives = "gives 1 task from 2 notes: Call; 1 cannot hold tasks"
      app.ro_preview.should contain(gives)
      2.times { app.recipe_step! }
      app.ro_detail.last.should eq(gives)
    end
  end

  # AC 2, frame readstep-02 A and B.
  it "says a call to a verb whose steps only read reads, in the preview and after it runs" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Look over [[Inbox]]", "Tasks of [[Inbox]] as inbox"])
      lines = app.ro_preview
      lines[lines.index!("line 2   Look over") + 1].should eq(RO_READS)
      app.recipe_step!
      app.ro_steps[0].should eq("ok  line 2  Look over  read")
      detail = app.ro_detail
      detail[detail.index!("line 2 called Look over, which ran 2 steps:") + 1].should eq(RO_READS)
      detail.should_not contain(RO_NOTHING)
    end
  end

  # AC 2, frame readstep-02 C: it takes tasks, but moves none.
  it "says the same of a verb that takes tasks and only reads them" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Tasks of [[Inbox]] as inbox", "Check inbox", "Tasks of inbox as again"])
      2.times { app.recipe_step! }
      app.ro_steps[1].should eq("ok  line 3  Check  read")
      detail = app.ro_detail
      detail.should contain("THIS STEP'S CHANGE")
      detail[detail.index!("line 3 called Check, which ran 1 step:") + 1].should eq(RO_READS)
      detail.should_not contain(Burl::UI::App::TASKS_NONE)
    end
  end

  # AC 2, frame readstep-02 D: nothing was written, so not "in one write".
  it "says the same of a verb that goes through a list and only reads" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Tasks of [[Inbox]] as inbox", "Check each inbox", "Tasks of inbox as again"])
      2.times { app.recipe_step! }
      app.ro_steps[1].should eq("ok  line 3  Check each, 3 tasks  read")
      detail = app.ro_detail
      detail[detail.index!("line 3 called Check each, which went through 3 tasks:") + 1].should eq(RO_READS)
      detail.should_not contain(RO_NOTHING)
    end
  end

  # A step given rows is drawn by its own file, under CHANGES: one that
  # only reads them says what a preview says, under THIS STEP'S CHANGE.
  it "says what a split of rows read, and the same of a verb that only reads rows" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Rows of [[Calls]] as found", "Decompose found as r and others",
                                                "Look at found", "Tasks of [[Inbox]] as inbox"])
      lines = app.ro_preview
      gives = lines[lines.index!("line 3   Decompose") + 1]
      gives.should start_with("gives 2 rows: ")
      2.times { app.recipe_step! }
      app.ro_steps[1].should start_with("ok  line 3  Decompose")
      app.recipe_step!
      app.ro_steps[2].should eq("ok  line 4  Look at  read")
      detail = app.ro_detail
      detail.should contain("THIS STEP'S CHANGE")
      detail[detail.index!("line 4 called Look at, which ran 1 step:") + 1].should eq(RO_READS)
      detail.should_not contain(RO_NOTHING)
    end
  end

  it "says what a split of rows gives after it runs, as its preview does" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Rows of [[Calls]] as found", "Decompose found as r and others",
                                                "Tasks of [[Inbox]] as inbox"])
      lines = app.ro_preview
      gives = lines[lines.index!("line 3   Decompose") + 1]
      2.times { app.recipe_step! }
      app.ro_detail.last(2).should eq(["THIS STEP'S CHANGE", gives])
    end
  end

  # AC 3, the control: a verb that also writes, and whose write finds its
  # work done, keeps its words. Green before the change and after it.
  it "keeps nothing to do for a verb whose write found its work done" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Keep [[Inbox]]", "Tasks of [[Inbox]] as inbox"], bound: true)
      lines = app.ro_preview
      lines[lines.index!("line 2   Keep") + 1].should eq("nothing to do: it is already done")
      app.recipe_step!
      app.ro_steps[0].should eq("ok  line 2  Keep  already done")
      app.ro_detail.should contain(RO_NOTHING)
    end
  end

  # AC 3, the trap in it: the verb's Move has no tasks to move, so only its
  # reading step ran. It is judged by its steps as written, not by what
  # ran, so it still says there was nothing to do. Green before and after.
  it "keeps nothing to do for a verb whose write had nothing to act on" do
    with_test_db do |db|
      app = ro_app(db, Burl::Notes.new(db.db), ["Sweep garden [[Inbox]]", "Tasks of [[Inbox]] as inbox"])
      app.ro_preview.should_not contain(RO_READS)
      app.recipe_step!
      app.ro_steps[0].should eq("ok  line 2  Sweep garden  already done")
      detail = app.ro_detail
      detail.should contain(RO_NOTHING)
      detail.should_not contain(RO_READS)
    end
  end
end

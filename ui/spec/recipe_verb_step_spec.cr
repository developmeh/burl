require "./spec_helper"
require "./support/app_helpers"

# Plan 430 slice 4b: step, step into and step out through a recipe that
# calls verb notes (REVIEW 1528 item 3; frames vn-step-at-verb,
# vn-step-into and vn-step-folded), asked of the app directly. Paul:
# "when we hit a verb we should have step and step into if we step into
# we also get a step out". Every `vs_` helper is this file's own: every ui
# spec compiles into one binary.
class Burl::UI::App
  def vs_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def vs_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def vs_accept! : Nil
    spec_accept_recipe! || raise "the recipe of the fixture was not accepted"
  end

  # The paused bar's buttons, by their words.
  def vs_buttons : Array(String)
    recipe_run_bar_parts[1].map(&.[0])
  end

  def vs_right : String
    recipe_run_bar_parts[2]
  end

  def vs_steps : Array(String)
    recipe_step_lines(recipe_run_state.not_nil!.run.not_nil!).map(&.[0])
  end

  def vs_detail : Array(String)
    state = recipe_run_state.not_nil!
    recipe_detail_lines(state, state.run.not_nil!).map(&.[0])
  end
end

# A verb note with two steps of its own, on its lines 5 and 6.
private VS_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# A verb note whose one step calls the one above: for step into at depth.
private VS_OUTER = "Verb: Tidy both {a: note} and {b: note}\n  Doc: Tidies two notes.\n  a: The first.\n  b: The second.\n  Archive both a and b"

# The app on a recipe that renames Z (line 2), calls `call` on X and Y
# (line 3), then renames W (line 4), accepted, with its body loaded.
private def vs_app(db : Burl::Database, notes : Burl::Notes, call : String = "Archive both") : Burl::UI::App
  recipe = notes.create(nil, "Tidy", "Recipe: Tidy\n  Rename [[Z]] to \"Z2\"\n  #{call} [[X]] and [[Y]]\n  Rename [[W]] to \"W2\"", format: "recipe")
  notes.create(nil, "Archive both", VS_VERB, format: "recipe")
  notes.create(nil, "Tidy both", VS_OUTER, format: "recipe")
  {"X", "Y", "Z", "W"}.each { |title| notes.create(nil, title) }
  db.save
  app = Burl::UI::App.new(notes, db)
  app.vs_window!
  app.vs_load!(recipe.id)
  app.vs_accept!
  app
end

private def vs_title(notes : Burl::Notes, title : String) : Burl::Note?
  notes.all.find { |n| n.title == title }
end

describe "Plan 430 slice 4b, stepping through a call to a verb note" do
  # Predicted (vn-step-at-verb): after line 2, paused before the call,
  # the bar has step and step into; the call says what it is under its
  # line; the right column says what each button would do, not a change.
  it "offers step and step into, paused before a call" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vs_app(db, notes)
      app.recipe_step!
      vs_title(notes, "Z2").should_not be_nil # the fixture: line 2 ran
      app.vs_buttons.should eq(["step", "step into", "continue", "stop"])
      app.vs_right.should eq("step 1 of 3  .  real run, paused")
      app.vs_steps.should eq(["ok  line 2  Rename  written", ">  line 3  Archive both",
                              "      a verb note, 2 steps", "    line 4  Rename  not run"])
      detail = app.vs_detail
      detail.should contain("NEXT")
      detail.any?(&.starts_with?("line 3 calls the verb note Archive both with a = ")).should be_true
      detail.should contain("step runs all of it and pauses at line 4.")
      detail.should_not contain("THIS STEP'S CHANGE")
    end
  end

  # Predicted (vn-step-into): step into pauses before the verb's first
  # step, its line 5, which calls a built-in: so step and step out, no
  # step into. The count runs over every step that runs a built-in. The
  # call is marked "..", its steps under it; the right column says which
  # verb, from where, and quotes the line. Nothing is archived yet.
  it "steps into the verb, with step out, and nests its steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vs_app(db, notes)
      app.recipe_step!
      app.recipe_step_into!
      app.vs_buttons.should eq(["step", "step out", "continue", "stop"])
      app.vs_right.should eq("step 1 of 4  .  real run, paused")
      app.vs_steps.should eq(["ok  line 2  Rename  written", "..  line 3  Archive both",
                              "    >  its line 5  Archive", "        its line 6  Archive  not run",
                              "    line 4  Rename  not run"])
      detail = app.vs_detail
      detail[0].should eq("INSIDE  Archive both, called from line 3")
      detail[1].should eq("its line 5: Archive a")
      detail.should contain("BINDINGS in Archive both")
      vs_title(notes, "X").not_nil!.archived?.should be_false

      # One step inside: X is archived, Y is not, and the bindings are the
      # verb's after its line 5.
      app.recipe_step!
      vs_title(notes, "X").not_nil!.archived?.should be_true
      vs_title(notes, "Y").not_nil!.archived?.should be_false
      app.vs_right.should eq("step 2 of 4  .  real run, paused")
      app.vs_detail.should contain("BINDINGS in Archive both, after its line 5")

      # Step out runs the rest of the verb and pauses after the call, back
      # in the recipe: no step into (line 4 calls a built-in), no step out.
      app.recipe_step_out!
      vs_title(notes, "Y").not_nil!.archived?.should be_true
      vs_title(notes, "W").should_not be_nil
      app.vs_buttons.should eq(["step", "continue", "stop"])
      app.vs_steps[1].should eq("ok  line 3  Archive both  written")
    end
  end

  # Predicted (vn-step-folded): step on the call runs the whole verb as
  # one step. The change column says it called the verb and ran 2 steps,
  # lists both archives, and shows the verb's own bindings once, dimmed.
  it "runs the whole verb as one step, and lists every change it made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vs_app(db, notes)
      app.recipe_step!
      app.recipe_step!
      vs_title(notes, "X").not_nil!.archived?.should be_true
      vs_title(notes, "Y").not_nil!.archived?.should be_true
      app.vs_buttons.should eq(["step", "continue", "stop"])
      detail = app.vs_detail
      at = detail.index("line 3 called Archive both, which ran 2 steps:").not_nil!
      detail[at + 1].should start_with("+ ")
      detail[at + 2].should start_with("+ ")
      gone = detail.index("Its own bindings, gone when it returned:").not_nil!
      detail[gone + 1].should start_with("a ")
      detail[gone + 2].should start_with("b ")
      detail.any?(&.starts_with?("today")).should be_true # the recipe's own, above
      detail[gone..].none?(&.starts_with?("today")).should be_true
    end
  end

  # Predicted (the coordinator's reading of item 3: step into at any
  # depth): inside a verb whose next step calls another verb note, the
  # bar has step into AND step out; stepping in again nests two levels.
  it "offers step into inside a verb whose next step calls another" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vs_app(db, notes, "Tidy both")
      app.recipe_step!
      app.recipe_step_into!
      app.vs_buttons.should eq(["step", "step into", "step out", "continue", "stop"])
      app.recipe_step_into!
      app.vs_buttons.should eq(["step", "step out", "continue", "stop"])
      app.vs_steps.should eq(["ok  line 2  Rename  written", "..  line 3  Tidy both",
                              "    ..  its line 5  Archive both",
                              "        >  its line 5  Archive", "            its line 6  Archive  not run",
                              "    line 4  Rename  not run"])
      app.vs_detail[0].should eq("INSIDE  Archive both, called from line 5")
    end
  end

  # Predicted (frame rl8-12): stepped over as one write, a list verb's
  # changes name what went through, never the note it went to. A task's move
  # says the task; a row made from a note says the note it was made from.
  it "names each task it moved and each note it made a row from" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "Trip")
      notes.create(box.id, "Garden")
      notes.create(nil, "Inbox", "Buy stamps\nCall Mom", format: "todotxt")
      notes.create(nil, "Today", "Walk the dog", format: "todotxt")
      notes.create(nil, "Filed", "| Item |\n| --- |", format: "markdown")
      { {"File", "task", "Move item to dest"}, {"Log", "note", "Add a row to dest from item"} }.each do |word, kind, step|
        notes.create(nil, word, <<-TEXT, format: "recipe")
          Verb: #{word} {item: #{kind}} into {dest: note}
            Doc: Takes one.
            item: the one to take
            dest: where it goes
            #{step}

          Verb: #{word} {items: #{kind}s} into {dest: note}
            Doc: Takes the first, then the rest.
            items: the ones to take
            dest: where they go
            Decompose items as item and others
            #{word} item into dest
            #{word} others into dest

          Verb: #{word} {items: no #{kind}s} into {dest: note}
            Doc: Nothing is left.
            items: the ones to take
            dest: where they go
          TEXT
      end
      db.save
      {"Tasks of [[Inbox]] as all\n  File all into [[Today]]" => ["+ move Buy stamps to Today", "+ move Call Mom to Today"],
       "Notes of [[Box]] as all\n  Log all into [[Filed]]"    => ["+ add a row to Filed: Trip", "+ add a row to Filed: Garden"]}.each_with_index do |(steps, said), at|
        recipe = notes.create(nil, "Go #{at}", "Recipe: Go #{at}\n  #{steps}", format: "recipe")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.vs_window!
        app.vs_load!(recipe.id)
        app.vs_accept!
        2.times { app.recipe_step! }
        app.vs_detail.select(&.starts_with?("+ ")).should eq said
      end
    end
  end
end

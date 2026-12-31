require "./spec_helper"
require "./support/app_helpers"

# Plan 430 slice 4b: a verb note's bar and its preview with values (REVIEW
# 1528 item 5, Paul: "(b) Preview it with values you give"; frame
# vn-verb-preview), asked of the app directly. Every `vv_` helper is this
# file's own: every ui spec compiles into one binary. Each example's
# comment says what was predicted before it first ran.
class Burl::UI::App
  def vv_load!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def vv_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def vv_bar : {String, Array(String), String}
    label, buttons, right = recipe_run_bar_parts
    {label, buttons.map(&.[0]), right}
  end

  def vv_values : Array(String)
    recipe_verb_value_lines(recipe_run_state.not_nil!).map(&.[0])
  end

  def vv_sights : Array(String)
    recipe_verb_sight_lines(recipe_run_state.not_nil!).map(&.[1])
  end

  def vv_type(text : String) : Nil
    text.each_char { |ch| type_char(ch) }
  end

  def vv_day : String
    recipe_run_day.to_s("%F")
  end

  def vv_field : String
    @verb_value_field.text
  end

  def vv_field_box(name : String) : {Int32, Int32}
    _, x, y, w, h = recipe_verb_field_boxes.find { |b| b[0] == name }.not_nil!
    {x + w // 2, y + h // 2}
  end
end

private VV_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# A verb note whose one step calls the one above.
private VV_OUTER = "Verb: Tidy both {a: note} and {b: note}\n  Doc: Tidies two notes.\n  a: The first.\n  b: The second.\n  Archive both a and b"

# The app on the verb note Archive both, with X and Y to give it, and
# `recipes` recipe notes, each calling `call`.
private def vv_app(db : Burl::Database, notes : Burl::Notes, recipes : Int32 = 0,
                   call : String = "Archive both") : {Burl::UI::App, Burl::Note}
  verb = notes.create(nil, "Archive both", VV_VERB, format: "recipe")
  notes.create(nil, "Tidy both", VV_OUTER, format: "recipe")
  {"X", "Y"}.each { |title| notes.create(nil, title) }
  recipes.times { |i| notes.create(nil, "R#{i}", "Recipe: R#{i}\n  #{call} [[X]] and [[Y]]", format: "recipe") }
  db.save
  app = Burl::UI::App.new(notes, db)
  app.vv_window!
  app.vv_load!(verb.id)
  {app, verb}
end

private def vv_title(notes : Burl::Notes, title : String) : Burl::Note
  notes.all.find { |n| n.title == title }.not_nil!
end

# A verb whose line 4 binds `shot` from its own argument and whose line 5
# binds `t` to a note its run would make.
private VV_BINDS = "Verb: File {n: note} named {name: text}\n  Doc: Files it.\n  n: The note.\n  name: The name.\n" \
                   "  Rename attachment \"shot.png\" of n to name as shot\n" \
                   "  Make note \"Fresh\" under n from template n as t"

describe "Plan 430 slice 4b, a verb note's preview with values" do
  # Predicted: a verb note shows VERB, not RUN, with only "preview", and
  # says who calls it and that nothing is written: no recipe, one, and
  # two (one of them through Tidy both, which calls it).
  it "has a VERB bar that says who calls it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_run_bar?.should be_false
      app.recipe_bar_word.should eq("VERB")
      app.vv_bar.should eq({"", ["preview"], "called by no recipe  .  nothing is written"})
    end
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes, recipes: 1)
      app.vv_bar[2].should eq("called by 1 recipe  .  nothing is written")
    end
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Through", "Recipe: Through\n  Tidy both [[X]] and [[Y]]", format: "recipe")
      app, _ = vv_app(db, notes, recipes: 1)
      app.vv_bar[2].should eq("called by 2 recipes  .  nothing is written")
    end
  end

  # Predicted: preview opens VALUES with a row per slot and nothing typed;
  # each step says it needs a value; the bar has preview and close.
  it "opens VALUES, and each step waits for its value" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      app.vv_bar[0..1].should eq({"preview with values", ["preview", "close"]})
      app.vv_values.should eq(["VALUES", "a  note  ", "b  note  "])
      app.vv_sights.should eq(["line 5   Archive", "needs a value for a", "line 6   Archive", "needs a value for b",
                               "Nothing is written. To run it, call it from a recipe."])
    end
  end

  # Predicted: Tab into a, type [[X]]: line 5 says what it would do to X
  # as the field changes, line 6 still needs b, and nothing is archived.
  it "previews what the verb would do with a value as it is typed, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-value-next"].call
      app.recipe_verb_value_focused?.should be_true
      app.vv_type("[[X]]")
      sights = app.vv_sights
      sights[1].should eq("would move X under a new Archive section")
      sights[2].should eq("would archive X")
      sights.should contain("needs a value for b")
      app.vv_values[1].should eq("a  note  [[X]]")
      vv_title(notes, "X").archived?.should be_false
    end
  end

  # Predicted: under a note slot, an open [[ lists the notes the link
  # picker would; Enter takes the highlighted one, with Down moving it,
  # as a link, and line 5 previews against that note.
  it "offers notes under a [[ and takes the one picked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-value-next"].call
      app.vv_type("[[Y")
      # The picker is fuzzy, as the link picker is: "Tidy both" holds a y,
      # so it is listed too, below Y. X holds none, so it is not.
      # A half-typed link is not an error while the picks are open.
      app.vv_values.none? { |l| l.includes?("no note is") }.should be_true
      titles = app.recipe_verb_picks.map(&.title)
      titles.first.should eq("Y")
      titles.should_not contain("X")
      # The highlighted row is marked ">", the other is not.
      app.vv_values.last(2)[0].should start_with("> Y")
      app.vv_values.last.should eq("  Tidy both  (top level)")
      app.@actions["recipe-verb-value-commit"].call
      app.vv_field.should eq("[[Y::#{vv_title(notes, "Y").stable_id}]]")
      app.recipe_verb_picks.should be_empty
      app.vv_sights[2].should eq("would archive Y")
      # A second Enter, with no [[ open, takes the value and gives up the
      # keyboard.
      app.@actions["recipe-verb-value-commit"].call
      app.recipe_verb_value_focused?.should be_false
      app.vv_values[1].should eq("a  note  [[Y]]")
    end
  end

  # Predicted: Escape puts the slot back to what it held before the field
  # took it; Tab moves on to the next slot, keeping what was typed.
  it "puts a value back on Escape and keeps it on Tab" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-value-next"].call
      app.vv_type("[[X]]")
      app.@actions["recipe-verb-value-next"].call # Tab to b
      app.vv_values[1].should eq("a  note  [[X]]")
      app.vv_type("[[Y]]")
      app.@actions["recipe-verb-value-cancel"].call
      app.recipe_verb_value_focused?.should be_false
      app.vv_values[2].should eq("b  note  ")
      app.vv_sights.should contain("needs a value for b")
    end
  end

  # Predicted: a link that names no note says so under VALUES, and its
  # steps still need a value.
  it "says when a link names no note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-value-next"].call
      app.vv_type("[[Nope]]")
      app.vv_values.should contain("a: no note is [[Nope]]")
      app.vv_sights[1].should eq("needs a value for a")
    end
  end

  # Predicted: a click on b's field gives it the keyboard; a click on the
  # panel elsewhere does not.
  it "gives a field the keyboard when it is clicked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _ = vv_app(db, notes)
      app.recipe_verb_preview!
      x, y = app.vv_field_box("b")
      app.recipe_run_clicked!(x, y).should be_true
      app.recipe_verb_value_focused?.should be_true
      app.vv_type("[[X]]")
      app.vv_values[2].should eq("b  note  [[X]]")
    end
  end

  # Predicted: a verb note with a lint problem opens no preview, and its
  # bar says how many problems, as a recipe's does.
  it "previews nothing for a verb note with problems" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      broken = notes.create(nil, "Broken", "Verb: Do the thing {a: note}\n  Doc: x\n  a: y\n  Frobnicate a", format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vv_window!
      app.vv_load!(broken.id)
      app.vv_bar[2].should eq("1 problem")
      app.recipe_verb_preview!
      app.recipe_run_state.try(&.panel.preview?).should_not be_true
    end
  end
end

describe "Plan 430 slice 4b, a verb note's preview: bindings and date words" do
  # Predicted: line 5 (the verb note's own numbering) says "shot = <the day>" once n and name are
  # given and the name is the date word `today`, expanded as the runner
  # would (REVIEW 1651 item 3); line 5, whose note only exists after its
  # run, says "t = set when it runs" (item 4). A slot not yet given gives
  # no binding value.
  it "shows what a step binds, and expands a date word as the runner does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      n = notes.create(nil, "N")
      Burl::Attachments.new(db.db).add(n.id, "shot.png", Bytes[1, 2, 3], "image/png")
      verb = notes.create(nil, "File it", VV_BINDS, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vv_window!
      app.vv_load!(verb.id)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-value-next"].call
      app.vv_type("[[N]]")
      app.@actions["recipe-verb-value-next"].call
      app.vv_type("today")
      sights = app.vv_sights
      sights.should contain("shot = #{app.vv_day}")
      sights.should contain("t = set when it runs")
    end
  end
end

# A verb whose clause reads a list and goes through it.
private VV_FILE_ALL = "Verb: File all {to: note}\n  Doc: Files every task.\n  to: Where.\n" \
                      "  Tasks of [[Inbox]] as t\n  Move t to to"

private def vv_list_app(items : Int32, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", Array.new(items) { |i| "Task #{i}" }.join("\n"), format: "todotxt")
    notes.create(nil, "Today", "", format: "todotxt")
    verb = notes.create(nil, "File all", VV_FILE_ALL, format: "recipe")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.vv_window!
    app.vv_load!(verb.id)
    yield app
  end
end

describe "CARRY1, a verb clause with a list previews off the frame" do
  # Predicted: nothing is previewed when the call returns; the list's
  # changes are there once the job has landed.
  it "counts, then shows what it previewed" do
    vv_list_app(5) do |app|
      app.recipe_verb_preview!
      app.focus_recipe_verb_value!("to")
      app.vv_type("[[Today]]")
      state = app.recipe_run_state.not_nil!
      state.counting.should_not be_nil
      state.foresight.should be_empty
      app.jobs.drain(10.seconds)
      state.counting.should be_nil
      state.foresight.flat_map(&.passes).size.should eq 5
    end
  end

  # Predicted: each letter stops the count before it.
  it "stops the count a typed value makes stale" do
    vv_list_app(5) do |app|
      app.recipe_verb_preview!
      app.focus_recipe_verb_value!("to")
      app.vv_type("[[Today]]")
      first = app.recipe_run_state.not_nil!.counting.not_nil!
      app.vv_type(" ")
      first.stopped?.should be_true
      app.jobs.drain(10.seconds)
      app.recipe_run_state.not_nil!.counting.should be_nil
    end
  end
end

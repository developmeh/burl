require "./spec_helper"

# Epic RECIPES 2, slice 2: `Add a row to` and `Add rows to` take a row,
# rows, a note or notes (SPEC 4, *How a row meets a table*; Paul,
# 2026-12-21, REVIEW 2859 Q3 and REVIEW 2867 Q4). Each example says what
# was predicted.

private RF_TABLE = "| Task | Who | Date |\n|---|---|---|"

private def rf_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

private def rf_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# The table's rows after `steps` run on a note Log that holds `table`.
private def rf_rows(steps : String, table : String = RF_TABLE, fails : String? = nil) : Array(String)
  rows = [] of String
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Log", format: "markdown", body: table).id
    run = rf_run(notes, steps)
    run.run!
    run.records.compact_map(&.reason).should eq(fails ? [fails] : [] of String)
    rows = rf_body(notes, id).split('\n')[2..]
  end
  rows
end

private def rf_verb_row(notes : Burl::Notes, id : Int64, row : String) : Nil
  args = Burl::Verbs::Args.new(JSON.parse(%({"n":#{id},"r":#{row},"_run_today":"2026-12-21"})))
  Burl::Verbs.find("rows.add_row").not_nil!.run(notes, args)
end

describe "Add a row from a row" do
  # Predicted: Declare's cells have no names, so they fill from the left;
  # Date is the run's day, and a value given for it is kept.
  it "fills a declared row from the left, and Date with the run's day" do
    rf_rows(%(  Declare "Call Ana" as thing\n  Add a row to [[Log]] from thing)).should eq ["| Call Ana |  | 2026-12-21 |"]
    rf_rows(%(  Declare "Call Ana" and "me" and "soon" as thing\n  Add a row to [[Log]] from thing))
      .should eq ["| Call Ana | me | soon |"]
  end

  it "stops at more cells than the table has columns" do
    rf_rows(%(  Declare "a" and "b" and "c" and "d" as thing\n  Add a row to [[Log]] from thing),
      fails: "this row has 4 cells, and the table in Log has 3 columns").should be_empty
  end

  # Predicted: a row with names goes by them, in any order and case, and a
  # name the table has not got stops the step.
  it "places a row with names by its columns" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: RF_TABLE).id
      rf_verb_row(notes, id, %({"who":"Ana","Task":"Call"}))
      rf_body(notes, id).should eq "#{RF_TABLE}\n| Call | Ana | 2026-12-21 |"
      expect_raises(Burl::Verbs::Refused, "the table in Log has no column Where; its columns are Task, Who, Date") do
        rf_verb_row(notes, id, %({"Task":"Call","Where":"home"}))
      end
    end
  end

  # Predicted (REVIEW 2867 Q4): every column the row gives is compared, not
  # the first alone, and a Date the table filled on another day is not.
  it "skips a row that is there, by every column it gives" do
    table = "#{RF_TABLE}\n| Call | Ana | 2026-12-01 |"
    rf_rows(%(  Declare "Call" and "Ana" as thing\n  Add a row to [[Log]] from thing), table).size.should eq 1
    rf_rows(%(  Declare "Call" and "Ben" as thing\n  Add a row to [[Log]] from thing), table).size.should eq 2
    rf_rows(%(  Declare "Call" and "Ana" and "2026-12-02" as thing\n  Add a row to [[Log]] from thing), table).size.should eq 2
  end

  # Predicted: a | in a value is escaped, and the escaped cell counts as
  # the same value the second time.
  it "escapes a value, and finds it again" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: RF_TABLE).id
      2.times { rf_verb_row(notes, id, %(["a|b"])) }
      rf_body(notes, id).should eq "#{RF_TABLE}\n| a\\|b |  | 2026-12-21 |"
    end
  end

  # Predicted: preview writes nothing, and undo gives the note back under
  # its lines' ids.
  it "previews, and is undone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: RF_TABLE).id
      ids = notes.blocks.of(id).map(&.stable_id)
      run = rf_run(notes, %(  Declare "Call" as thing\n  Add a row to [[Log]] from thing))
      run.preview[1].changes.map(&.runs).should eq [[BurlRecipe::LineRun.new(ids.size, [] of String, ["| Call |  | 2026-12-21 |"])]]
      rf_body(notes, id).should eq RF_TABLE
      run.run!
      run.undo!
      rf_body(notes, id).should eq RF_TABLE
      notes.blocks.of(id).map(&.stable_id).should eq ids
    end
  end

  it "stops at a note with no table, and one that is archived" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plain = notes.create(nil, "Plan", format: "markdown", body: "words").id
      expect_raises(Burl::Verbs::Refused, "Plan has no table") { rf_verb_row(notes, plain, %(["a"])) }
      old = notes.create(nil, "Old", format: "markdown", body: RF_TABLE).id
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{old}}))))
      expect_raises(Burl::Verbs::Refused, "Old is archived, so it is read-only") { rf_verb_row(notes, old, %(["a"])) }
    end
  end
end

describe "Add a row from a note, and rows from lists" do
  # Predicted (REVIEW 2859 Q3): the first column links to the note, and a
  # note there already is skipped though its title changed since.
  it "links to each note once, through a rename" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: "## Kids\n| Note | Date |\n|---|---|").id
      box = notes.create(nil, "Box").id
      one = notes.create(box, "One")
      two = notes.create(box, "Two")
      steps = %(  Notes of [[Box]] as kids\n  Add rows to table named "Kids" in [[Log]] from kids)
      rf_run(notes, steps).run!
      rows = ["| [[One::#{one.stable_id}]] | 2026-12-21 |", "| [[Two::#{two.stable_id}]] | 2026-12-21 |"]
      rf_body(notes, id).split('\n')[3..].should eq rows
      Burl::Verbs.find("note.retitle").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{one.id},"title":"First"}))))
      rf_run(notes, steps).run!
      rf_body(notes, id).split('\n').size.should eq 5
    end
  end

  it "links to one note a step names" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: "| Note |\n|---|").id
      plan = notes.create(nil, "Plan")
      rf_run(notes, "  Add a row to [[Log]] from [[Plan]]").run!
      rf_body(notes, id).split('\n').last.should eq "| [[Plan::#{plan.stable_id}]] |"
    end
  end

  # Predicted: rows of one table go into another by their columns' names,
  # and an empty list changes nothing.
  it "copies rows by their columns' names" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: RF_TABLE).id
      notes.create(nil, "Team", format: "markdown", body: "| Who | Task |\n|---|---|\n| Ana | Call |\n| Ben | Write |")
      notes.create(nil, "None", format: "markdown", body: "| Who |\n|---|")
      rf_run(notes, "  Rows of [[Team]] as team\n  Add rows to [[Log]] from team\n  Rows of [[None]] as none\n  Add rows to [[Log]] from none").run!
      rf_body(notes, id).split('\n')[2..].should eq ["| Call | Ana | 2026-12-21 |", "| Write | Ben | 2026-12-21 |"]
    end
  end

  # Predicted: one row in the step list for every form of each.
  it "is offered as one Add a row and one Add rows" do
    with_test_db do |db|
      vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
      Burl::Recipe::Complete.steps("Add a row", vocabulary).count(&.signature.pattern.starts_with?("Add a row")).should eq 1
      Burl::Recipe::Complete.steps("Add rows", vocabulary).count(&.signature.pattern.starts_with?("Add rows")).should eq 1
    end
  end
end

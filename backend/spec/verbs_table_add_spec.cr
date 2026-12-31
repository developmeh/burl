require "./spec_helper"

# Epic RECIPES 2, slice 2: `Add table "Filed calls" to [[Calls log]] with
# columns "Task" and "Date"` (Paul, 2026-12-21, REVIEW 2859 Q6). Each
# example says what was predicted.

private def tt_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

private def tt_marks(notes : Burl::Notes, steps : String) : Array(String)
  Burl::Recipe.lint("Recipe: R\n#{steps}", "recipe", Burl::Recipe::Vocabulary.of(notes)).map(&.message)
end

private def tt_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

private TT_ADD   = %(  Add table "Filed calls" to [[Log]] with columns "Task" and "Date")
private TT_TABLE = "## Filed calls\n\n| Task | Date |\n| --- | --- |"

describe "Add table" do
  # Predicted: the heading, a blank line and an empty table, with a blank
  # line above when the note does not end in one.
  it "adds a heading and an empty table at the end of the note" do
    {"" => TT_TABLE, "a" => "a\n\n#{TT_TABLE}", "a\n" => "a\n\n#{TT_TABLE}", "a\n\n" => "a\n\n#{TT_TABLE}"}.each do |before, after|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        id = notes.create(nil, "Log", format: "markdown", body: before).id
        tt_run(notes, TT_ADD).run!
        tt_body(notes, id).should eq after
        BurlMd.named_tables(after).last.table.not_nil!.header.should eq ["Task", "Date"]
      end
    end
  end

  # Predicted: nothing written the second time, whatever the columns and
  # the name's case; a heading of the name with no table is no table.
  it "leaves a note that has a table of that name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: "# filed CALLS\n| Who |\n|---|\n| Ana |").id
      run = tt_run(notes, TT_ADD)
      run.preview[0].changes.should be_empty
      run.run!
      run.records[0].outcome.already_done?.should be_true
      tt_body(notes, id).should eq "# filed CALLS\n| Who |\n|---|\n| Ana |"
      notes.set_body(id, "# Filed calls\nNone.")
      tt_run(notes, TT_ADD).run!
      tt_body(notes, id).should eq "# Filed calls\nNone.\n\n#{TT_TABLE}"
    end
  end

  # Predicted: the preview writes nothing, the lines that were there keep
  # their ids, and undo gives the note back.
  it "previews, keeps the lines it does not touch, and is undone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: "a\nb").id
      ids = notes.blocks.of(id).map(&.stable_id)
      run = tt_run(notes, TT_ADD)
      run.preview[0].changes.map(&.runs).should eq [[BurlRecipe::LineRun.new(2, [] of String, ["", *TT_TABLE.lines])]]
      tt_body(notes, id).should eq "a\nb"
      run.run!
      notes.blocks.of(id).map(&.stable_id).first(2).should eq ids
      run.undo!
      tt_body(notes, id).should eq "a\nb"
      notes.blocks.of(id).map(&.stable_id).should eq ids
    end
  end

  # Predicted: a | in a name is escaped, so it makes no column, and a name
  # of several lines is one.
  it "writes names as text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Log", format: "markdown", body: "").id
      args = Burl::Verbs::Args.new(JSON.parse({"name" => "Two\nlines", "n" => id, "c" => ["a|b", "c"]}.to_json))
      Burl::Verbs.find("table.add").not_nil!.run(notes, args)
      table = BurlMd.named_tables(tt_body(notes, id)).first
      table.name.should eq "Two lines"
      table.table.not_nil!.columns.should eq 2
    end
  end

  it "stops at a note of another format, one that is archived, and names it cannot use" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Log", format: "markdown", body: "").id
      list = notes.create(nil, "List", format: "todotxt", body: "").id
      old = notes.create(nil, "Old", format: "markdown", body: "").id
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{old}}))))
      {
        {"Calls", list, ["Task"]}        => "List is a todo.txt note; a table goes into a markdown note",
        {"Calls", old, ["Task"]}         => "Old is archived, so it is read-only",
        {" ", log, ["Task"]}             => "a table needs a name",
        {"Calls", log, ["Task", ""]}     => "each column needs a name",
        {"Calls", log, ["Date", "date"]} => "two columns are named Date",
      }.each do |(name, note, columns), reason|
        args = Burl::Verbs::Args.new(JSON.parse({"name" => name, "n" => note, "c" => columns}.to_json))
        expect_raises(Burl::Verbs::Refused, reason) { Burl::Verbs.find("table.add").not_nil!.preview(notes, args) }
      end
    end
  end
end

describe "a step that names a table an earlier step adds" do
  # Predicted: no mark while writing, and the preview adds the row to the
  # table the line above would add (note 3209); then the run adds it.
  it "is not marked, previews with the table, and runs" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Log", format: "markdown", body: "").id
      notes.create(nil, "Inbox", format: "todotxt", body: "Call the bank")
      steps = "  Tasks of [[Inbox]] as calls\n  Decompose calls as call and others"
      add = %(  Add a row to table named "Filed calls" in [[Log]] from call)
      run = tt_run(notes, "#{TT_ADD}\n#{steps}\n#{add}")
      sight = run.preview[3]
      sight.reason.should be_nil
      sight.changes.flat_map { |c| c.differing[0] }.should eq ["| Call the bank | 2026-12-21 |"]
      run.run!
      run.status.done?.should be_true
      tt_body(notes, log).should eq "#{TT_TABLE}\n| Call the bank | 2026-12-21 |"
    end
  end

  # Predicted: only a step below it, for the same note and name, is
  # excused; a table nothing adds is still marked.
  it "is marked when the table is added below it, elsewhere, or by another name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Log", format: "markdown", body: "")
      notes.create(nil, "Other", format: "markdown", body: "")
      find = %(  Find table named "Filed calls" in [[Log]] as filed)
      gone = "R reads the table Filed calls in Log, which is gone."
      tt_marks(notes, "#{TT_ADD}\n#{find}").should be_empty
      tt_marks(notes, "#{find}\n#{TT_ADD}").should eq [gone]
      tt_marks(notes, "#{TT_ADD.sub("Log", "Other")}\n#{find}").should eq [gone]
      tt_marks(notes, "#{TT_ADD.sub("Filed", "Other")}\n#{find}").should eq [gone]
    end
  end
end

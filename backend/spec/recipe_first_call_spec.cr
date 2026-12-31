require "./spec_helper"

# REVIEW 3201: the card of a name set inside a verb shows its value from the
# first call of that verb, in the order calls run. `Run#first_calls` reads it
# off the plan a preview made. Helpers are prefixed `fc_`.
private FC_DAY = Time.utc(2026, 8, 23)

# "Alpha" has no children and "Beta" has one, so the first call of `List`
# finds nothing and the second finds something.
private def fc_notes(db : Burl::Database) : Burl::Notes
  notes = Burl::Notes.new(db.db)
  burl = notes.create(nil, "Burl")
  notes.create(burl.id, "Index")
  notes.create(burl.id, "Alpha")
  beta = notes.create(burl.id, "Beta")
  notes.create(beta.id, "Beta child")
  notes.create(nil, "Today", "", format: "todotxt")
  notes
end

private FC_INDEX = <<-RECIPE
  Recipe: Index the devlog
    Notes of [[Burl]] without title "Index" as entries
    List entries

  Verb: List {t: notes}
    Doc: Writes a line for each note, then its children.
    t: the notes to list
    Decompose t as page and others
    Notes of page as kids
    Add text "- {page.link}" to [[Index]]
    Indent kids
    List others

  Verb: List {t: no notes}
    Doc: Nothing is left.
    t: the empty list

  Verb: Indent {t: notes}
    Doc: Writes an indented line for each note.
    t: the notes to list
    Decompose t as child and more
    Add text "  - {child.link}" to [[Index]]
    Indent more

  Verb: Indent {t: no notes}
    Doc: Nothing is left.
    t: the empty list
  RECIPE

private def fc_calls(notes : Burl::Notes, body : String) : Array(BurlRecipe::Run::FirstCall)
  id = notes.create(nil, "R", body, format: "recipe").id
  vocabulary = Burl::Recipe::Vocabulary.of(notes, {id, body})
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, id)
  raise plan if plan.is_a?(String)
  run = Burl::Recipe::Run.new(notes, plan, vocabulary, FC_DAY, pressed: true)
  run.preview
  run.first_calls
end

private def fc_line(body : String, text : String) : Int32
  body.lines.index! { |line| line.strip == text } + 1
end

private def fc_of(calls : Array(BurlRecipe::Run::FirstCall), name : String) : BurlRecipe::Run::FirstCall
  calls.find! { |call| call.known.name == name }
end

private def fc_count(value : BurlRecipe::Run::Value?) : Int32
  value.as(BurlRecipe::SetValue).count
end

# FC_INDEX with a line before it that changes "Alpha", last changed long ago.
private def fc_changed(db : Burl::Database, notes : Burl::Notes) : String
  db.db.exec("UPDATE notes SET updated_at = '2020-05-05T12:00:00.000Z' WHERE title = 'Alpha'")
  FC_INDEX.sub("  Notes of [[Burl]]", "  Add text \"more\" to [[Alpha]]\n  Notes of [[Burl]]")
end

describe "BurlRecipe::Run#first_calls" do
  it "gives the first call's value, though a later call finds more" do
    with_test_db do |db|
      kids = fc_of(fc_calls(fc_notes(db), FC_INDEX), "kids")
      kids.known.line.should eq fc_line(FC_INDEX, "Notes of page as kids")
      fc_count(kids.known.value).should eq 0
      {kids.call, kids.calls}.should eq({1, 2})
    end
  end

  it "says what that call was given" do
    with_test_db do |db|
      kids = fc_of(fc_calls(fc_notes(db), FC_INDEX), "kids")
      kids.given.should eq({"page", "Alpha"})
    end
  end

  it "says the slot of a call that goes through no list" do
    body = <<-RECIPE
      Recipe: R
        Notes of [[Burl]] as entries
        Look entries

      Verb: Look {t: notes}
        Doc: d
        t: the list
        Decompose t as one and others
      RECIPE
    with_test_db do |db|
      one = fc_of(fc_calls(fc_notes(db), body), "one")
      one.given.should eq({"t", "3 notes"})
      one.known.value.should_not be_nil
    end
  end

  # `Indent` is first called with Alpha's children, of which there are none,
  # so its empty clause runs and binds nothing. Its first call that binds
  # `child` is Beta's.
  it "reads a verb called inside a verb" do
    with_test_db do |db|
      child = fc_of(fc_calls(fc_notes(db), FC_INDEX), "child")
      child.known.value.should_not be_nil
      {child.call, child.calls}.should eq({1, 1})
    end
  end

  it "gives no names of the recipe's own" do
    with_test_db do |db|
      fc_calls(fc_notes(db), FC_INDEX).map(&.known.name).should_not contain "entries"
    end
  end

  # The first call reads a note an earlier step writes, so what it is given
  # is not known before the run. The second call could be read, and is not
  # the first.
  it "shows no later call's value when the first waits on a line" do
    body = <<-RECIPE
      Recipe: R
        Add text "x" to [[Today]]
        Tasks of [[Today]] with status "open" as now
        Sweep now

      Verb: Sweep {t: tasks}
        Doc: d
        t: the list
        Decompose t as one and others
      RECIPE
    with_test_db do |db|
      one = fc_of(fc_calls(fc_notes(db), body), "one")
      one.known.value.should be_nil
      one.known.waits_on.should eq fc_line(body, %(Add text "x" to [[Today]]))
    end
  end

  # The run stops at a step that would fail, so a call below it never runs.
  it "shows no value for a call below a step that would fail" do
    body = <<-RECIPE
      Recipe: R
        Notes of [[Today]] as none
        Decompose none as one and more
        Notes of [[Burl]] as entries
        Look entries

      Verb: Look {t: notes}
        Doc: d
        t: the list
        Decompose t as one and others
      RECIPE
    with_test_db do |db|
      one = fc_of(fc_calls(fc_notes(db), body), "one")
      one.known.value.should be_nil
      one.known.reason.should eq "not run: line 3 would fail"
    end
  end

  # The preview shows a note an earlier line changes as changed today, and
  # the card says what the preview does.
  it "reads a note's fields as the preview has them after the lines before" do
    with_test_db do |db|
      notes = fc_notes(db)
      page = fc_of(fc_calls(notes, fc_changed(db, notes)), "page")
      page.known.fields.to_h["updated"].should eq Time.local.to_s("%Y-%m-%d")
    end
  end
end

private def fc_run(db : Burl::Database, body : String) : BurlRecipe::Run
  notes = fc_notes(db)
  id = notes.create(nil, "R", body, format: "recipe").id
  vocabulary = Burl::Recipe::Vocabulary.of(notes, {id, body})
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, id)
  raise plan if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, FC_DAY, pressed: true)
end

private def fc_ran(run : BurlRecipe::Run, name : String) : BurlRecipe::Run::FirstCall
  fc_of(run.first_calls_ran, name)
end

describe "BurlRecipe::Run#first_calls_ran" do
  it "waits on the recipe's line before the run reaches the call" do
    with_test_db do |db|
      run = fc_run(db, FC_INDEX)
      run.step!.should be_true
      kids = fc_ran(run, "kids")
      kids.known.value.should be_nil
      kids.known.waits_on.should eq fc_line(FC_INDEX, "List entries")
    end
  end

  it "keeps the first call once the run has finished" do
    with_test_db do |db|
      run = fc_run(db, FC_INDEX)
      run.run!
      kids = fc_ran(run, "kids")
      fc_count(kids.known.value).should eq 0
      {kids.call, kids.calls}.should eq({1, 2})
      kids.given.should eq({"page", "Alpha"})
    end
  end

  # A list call is one write, which step into looks at and runs whole, so
  # only a call that goes through no list can be paused in.
  it "gives the value of the call the run is stepped into" do
    body = <<-RECIPE
      Recipe: R
        Notes of [[Burl]] without title "Index" as entries
        Look [[Alpha]]
        Look [[Beta]]

      Verb: Look {n: note}
        Doc: d
        n: the note
        Notes of n as kids
        Notes of n as again
      RECIPE
    with_test_db do |db|
      run = fc_run(db, body)
      run.step!
      run.step!
      run.step_into!
      run.step!
      kids = fc_ran(run, "kids")
      fc_count(kids.known.value).should eq 1
      {kids.call, kids.calls}.should eq({2, 2})
      kids.given.should eq({"n", "Beta"})
      fc_ran(run, "again").known.waits_on.should eq fc_line(body, "Notes of n as again")
    end
  end
end

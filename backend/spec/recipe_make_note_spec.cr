require "./spec_helper"

# Plan 430, RL8 unit 6 (plan 2763; REVIEW 2764 Q1 and Q3), run in a real
# notebook. `Make todo.txt note "Errands" under [[Lists]]` makes an empty
# note of a format, named by the word the New note menu uses: markdown,
# todo.txt, plain, rich text or code. A note made from a template has the
# template's format, and a recipe that moves tasks into it previews and
# runs as one (Paul, 2026-12-20: "from template should create its new
# notes of the same type as the template"). A note of that title already
# under the parent in another format fails the step, and nothing is
# made. Each example says what was predicted.

private def mn_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 21))
end

private def mn_child(notes : Burl::Notes, parent : Burl::Note, title : String) : Burl::Note?
  notes.children(parent.id).find { |n| n.title == title }
end

private MN_FORMATS = {"markdown" => "markdown", "todo.txt" => "todotxt", "plain" => "plain",
                      "rich text" => "richtext", "code" => "code"}

describe "Make note from a template keeps its format (plan 430, RL8 unit 6)" do
  # Predicted (Paul's shape, REVIEW 2764): the Move after the Make note
  # waits on it in the preview rather than refusing a note it cannot see
  # yet, and the run makes a todo.txt Copy. Copied from child, Copy already
  # holds child's +home task, so the Move leaves it where it is (REVIEW
  # 2749: a task the target has stays), and child keeps it.
  it "previews and runs a move into a note made from a todo.txt template" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "root", format: "markdown", body: "")
      child = notes.create(nil, "child", format: "todotxt", body: "Buy stamps +home\nRead a book +fun")
      body = "Recipe: R\n  Make note \"Copy\" under [[root]] from template [[child]] as copy\n" \
             "  Move open tasks of \"home\" from [[child]] to copy"
      sights = mn_run(notes, body).preview
      sights[1].reason.should eq("known once line 2 has run")
      run = mn_run(notes, body)
      run.run!
      run.status.done?.should be_true
      copy = mn_child(notes, root, "Copy").not_nil!
      copy.format.should eq("todotxt")
      copy.body.should eq("Buy stamps +home\nRead a book +fun")
      notes.find(child.id).not_nil!.body.should eq("Buy stamps +home\nRead a book +fun")
    end
  end

  # Predicted (Paul's intent in "list test", plan 2763): an empty todo.txt
  # Copy made with Make todo.txt note takes child's open +home task, and
  # child keeps only the rest.
  it "moves tasks out of a note into an empty todo.txt note it made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "root", format: "markdown", body: "")
      child = notes.create(nil, "child", format: "todotxt", body: "Buy stamps +home\nRead a book +fun")
      body = "Recipe: R\n  Make todo.txt note \"Copy\" under [[root]] as copy\n" \
             "  Move open tasks of \"home\" from [[child]] to copy"
      run = mn_run(notes, body)
      run.run!
      run.status.done?.should be_true
      mn_child(notes, root, "Copy").not_nil!.body.should eq("Buy stamps +home")
      notes.find(child.id).not_nil!.body.should eq("Read a book +fun")
    end
  end

  # Predicted (REVIEW 2764 Q3): a Copy already under root as markdown
  # fails the step from a todo.txt template, in the preview first, and
  # nothing is made or moved.
  it "fails when a note of that title is already there in another format" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "root", format: "markdown", body: "")
      notes.create(root.id, "Copy", format: "markdown", body: "old")
      notes.create(nil, "child", format: "todotxt", body: "Buy stamps +home")
      body = "Recipe: R\n  Make note \"Copy\" under [[root]] from template [[child]] as copy"
      text = "Copy is already under root as a markdown note; the template is todo.txt; nothing was made"
      mn_run(notes, body).preview[0].reason.should eq("would fail: #{text}")
      run = mn_run(notes, body)
      run.run!
      run.status.failed?.should be_true
      run.records[0].reason.should eq(text)
      notes.children(root.id).map(&.title).should eq(["Copy"])
    end
  end

  # Predicted: the same format is the one-note-a-day rule as before: the
  # note is there, so the step is already done and makes none.
  it "keeps a note of that title in the template's format, as already done" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "root", format: "markdown", body: "")
      notes.create(root.id, "Copy", format: "todotxt", body: "")
      notes.create(nil, "child", format: "todotxt", body: "Buy stamps +home")
      run = mn_run(notes, "Recipe: R\n  Make note \"Copy\" under [[root]] from template [[child]] as copy")
      run.run!
      run.status.done?.should be_true
      run.records[0].outcome.already_done?.should be_true
      notes.children(root.id).size.should eq(1)
    end
  end
end

describe "Make <format> note (plan 430, RL8 unit 6)" do
  # Predicted (REVIEW 2764 Q1): each format word makes an empty note of
  # that format under the parent, and `as` names it.
  it "makes an empty note of each format the New note menu names" do
    MN_FORMATS.each do |word, format|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        lists = notes.create(nil, "Lists", format: "markdown", body: "")
        run = mn_run(notes, "Recipe: R\n  Make #{word} note \"Errands\" under [[Lists]] as list")
        run.run!
        run.status.done?.should be_true
        made = mn_child(notes, lists, "Errands").not_nil!
        made.format.should eq(format)
        made.body.should eq("")
        run.bindings["list"].should eq(made.id)
      end
    end
  end

  # Predicted (Paul's ask, plan 2763): tasks move into the todo.txt note
  # the step made, named by its `as`.
  it "moves tasks into the todo.txt note it made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      lists = notes.create(nil, "Lists", format: "markdown", body: "")
      notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
      body = "Recipe: R\n  Make todo.txt note \"Errands\" under [[Lists]] as list\n" \
             "  Tasks of [[Inbox]] with status \"open\" as t\n  Move t to list"
      run = mn_run(notes, body)
      run.run!
      run.status.done?.should be_true
      mn_child(notes, lists, "Errands").not_nil!.body.should eq("Buy stamps +home")
    end
  end

  # Predicted: run twice the same day, the second run finds the note and
  # makes none, as Make note from a template does.
  it "makes one note when run twice in a day" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      lists = notes.create(nil, "Lists", format: "markdown", body: "")
      body = "Recipe: R\n  Make todo.txt note \"Errands\" under [[Lists]] as list"
      2.times { mn_run(notes, body).run! }
      notes.children(lists.id).map(&.title).should eq(["Errands"])
    end
  end

  # Predicted (REVIEW 2764 Q3, for this step): a note of that title in
  # another format fails it, in the preview first, and nothing is made.
  it "fails when a note of that title is already there in another format" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      lists = notes.create(nil, "Lists", format: "markdown", body: "")
      notes.create(lists.id, "Errands", format: "markdown", body: "")
      body = "Recipe: R\n  Make todo.txt note \"Errands\" under [[Lists]] as list"
      text = "Errands is already under Lists as a markdown note, not todo.txt; nothing was made"
      mn_run(notes, body).preview[0].reason.should eq("would fail: #{text}")
      run = mn_run(notes, body)
      run.run!
      run.status.failed?.should be_true
      run.records[0].reason.should eq(text)
      notes.children(lists.id).size.should eq(1)
    end
  end

  # Predicted: one undo takes the made note away.
  it "undoes the note it made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      lists = notes.create(nil, "Lists", format: "markdown", body: "")
      run = mn_run(notes, "Recipe: R\n  Make todo.txt note \"Errands\" under [[Lists]] as list")
      run.run!
      run.undo!
      notes.children(lists.id).should be_empty
    end
  end
end

private def mn_offers(query : String) : Array(Burl::Recipe::Complete::Offer)
  offers = [] of Burl::Recipe::Complete::Offer
  with_test_db do |db|
    offers = Burl::Recipe::Complete.steps(query, Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db)))
  end
  offers
end

private def mn_family(offers : Array(Burl::Recipe::Complete::Offer)) : Array(Burl::Recipe::Complete::Offer)
  offers.select(&.signature.name.starts_with?("note.make_"))
end

describe "the step list's Make <format> note row (plan 430, RL8 unit 6)" do
  # Predicted (burl-coordinator, option (b)): the five are one row, Make
  # todo.txt note when they rank alike, whose Doc line names all five.
  it "offers the five as one row, Make todo.txt note, naming every format" do
    family = mn_family(mn_offers("Ren"))
    family.map(&.signature.pattern).should eq(["Make todo.txt note {title: text} under {parent: note}"])
    family[0].doc[0][1].should eq("Makes a new, empty note under a note, of the format its words name: " \
                                  "Make markdown note, Make todo.txt note, Make plain note, Make rich text note, Make code note.")
  end

  # Predicted: the row shows the member the words found, when only one
  # matches them.
  it "shows the format the typed words name" do
    mn_family(mn_offers("Make rich")).map(&.signature.pattern).should eq(["Make rich text note {title: text} under {parent: note}"])
    mn_family(mn_offers("Arch")).map(&.signature.name).should eq(["note.make_richtext"])
  end

  # Predicted: every format's full line lints clean, whichever row the
  # list showed.
  it "reads every format's full line as its own step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Lists", format: "markdown", body: "")
      MN_FORMATS.each_key do |word|
        body = "Recipe: R\n  Make #{word} note \"Errands\" under [[Lists]] as list"
        vocabulary = Burl::Recipe::Vocabulary.of(notes)
        Burl::Recipe.lint(body, "recipe", vocabulary, nil).should be_empty
      end
    end
  end
end

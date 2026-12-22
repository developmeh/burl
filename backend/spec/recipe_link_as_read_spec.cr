require "./spec_helper"

# A link in a note holds its note's id, `[[Plan::<id>]]`, which burl hides
# in a body and nowhere else. A value a recipe fills in can hold such a link,
# so where burl shows the text as it is, a title or a run's reason, the link
# has to stand as it reads: `[[Plan]]` (plan 430; burl-coordinator,
# 2026-12-22). Each example says what was predicted.

private AR_ONE = "  Tasks of [[Inbox]] as all\n  Decompose all as one and others\n"

# Runs `steps` after a task `See [[Plan::<id>]]` is held as `one`.
private def ar_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{AR_ONE}#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22)).tap(&.run!)
end

private def ar_notes(db : Burl::Database) : {Burl::Notes, String}
  notes = Burl::Notes.new(db.db)
  link = "[[Plan::#{notes.create(nil, "Plan").stable_id}]]"
  notes.create(nil, "Inbox", "See #{link}", format: "todotxt")
  {"Box", "Old", "Shape"}.each { |title| notes.create(nil, title) }
  {notes, link}
end

private def ar_titles(notes : Burl::Notes) : Array(String)
  notes.all.map(&.title) - {"Plan", "Inbox", "Box", "Old", "Shape", "R"}.to_a
end

describe "a link a recipe fills in, where burl shows text as it is" do
  # Predicted: one note, titled with the link as it reads, for each step
  # that gives a title.
  {"Make markdown note \"{one}\" under [[Box]]"                => "See [[Plan]]",
   "Make note \"{one}\" under [[Box]] from template [[Shape]]" => "See [[Plan]]",
   "Rename [[Old]] to \"{one}\""                               => "See [[Plan]]",
   "Rename [[Old]] to \"About {one} on {today}\""              => "About See [[Plan]] on 2026-12-22"}.each do |step, title|
    it "has no id in the title from #{step.split('"').first.strip}#{" with a day" if step.includes?("{today}")}#{" from a template" if step.includes?("template")}" do
      with_test_db do |db|
        notes, _ = ar_notes(db)
        run = ar_run(notes, "  #{step}")
        run.records.compact_map(&.reason).should be_empty
        ar_titles(notes).should eq [title]
      end
    end
  end

  # Predicted: a link in a row's cell and one written in the step's own quote
  # are no different.
  it "has no id in a title from a row, or from the step's own words" do
    with_test_db do |db|
      notes, link = ar_notes(db)
      run = ar_run(notes, "  Make note \"{name}\" under [[Box]] from template [[Shape]] with:\n    | name |\n    | On #{link} |\n" \
                          "  Rename [[Old]] to \"After #{link}\"")
      run.records.compact_map(&.reason).should be_empty
      ar_titles(notes).sort.should eq ["After [[Plan]]", "On [[Plan]]"]
    end
  end

  # Predicted: nor in the title of a note under the template that the row fills.
  it "has no id in the title of a note a template holds" do
    with_test_db do |db|
      notes, link = ar_notes(db)
      shape = notes.all.find! { |note| note.title == "Shape" }.id
      notes.create(shape, "Notes on {name}")
      run = ar_run(notes, "  Make note \"New\" under [[Box]] from template [[Shape]] with:\n    | name |\n    | #{link} |")
      ar_titles(notes).sort.should eq ["New", "Notes on [[Plan]]", "Notes on {name}"]
      # And the preview, which lists the notes by their path, says the same.
      run.records.flat_map(&.changes).map(&.before).should contain("New > Notes on [[Plan]]")
    end
  end

  # Predicted: the note made is found by its title, so a second step the same
  # day makes no second note.
  it "is the same title to a step that runs twice" do
    with_test_db do |db|
      notes, _ = ar_notes(db)
      run = ar_run(notes, "  Make markdown note \"{one}\" under [[Box]]\n" * 2)
      run.records.compact_map(&.reason).should be_empty
      ar_titles(notes).should eq ["See [[Plan]]"]
    end
  end

  # Predicted: nor in the name a file is given.
  it "has no id in the name of a file" do
    with_test_db do |db|
      notes, _ = ar_notes(db)
      box = notes.all.find! { |note| note.title == "Box" }.id
      notes.attachments.add_sqlar(box, "shot.png", "png".to_slice)
      run = ar_run(notes, "  Rename attachment \"shot.png\" of [[Box]] to \"{one}.png\"")
      run.records.compact_map(&.reason).should be_empty
      notes.attachments.list(box).map(&.filename).should eq ["See [[Plan]].png"]
    end
  end

  # Predicted: a step's reason, which the run keeps and the history shows,
  # says the link as it reads.
  it "has no id in why a step failed" do
    with_test_db do |db|
      notes, _ = ar_notes(db)
      run = ar_run(notes, "  Archive \"{one}\"")
      run.records.compact_map(&.reason).should eq ["there is no note See [[Plan]]"]
    end
  end

  # The control: a task that moves keeps its link's id, since a body hides it
  # and the id is what keeps the link on its note.
  it "keeps its id in a body" do
    with_test_db do |db|
      notes, link = ar_notes(db)
      today = notes.create(nil, "Today", "Walk", format: "todotxt").id
      ar_run(notes, "  Move all to [[Today]]")
      notes.find(today).not_nil!.body.should contain link
    end
  end
end

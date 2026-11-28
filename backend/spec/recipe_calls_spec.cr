require "./spec_helper"

# Plan 430, VERBLINKS (review 2026-11-28, items 1-3): which steps of a
# body call which verb, the CALLS list the context pane draws, and the
# notes a verb note is USED BY. Each example says what was predicted
# before it first ran.

private RC_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

private RC_RECIPE = "Recipe: Tidy\n  Rename [[Inbox]] to \"Inbox {today}\" as box\n  Archive both box and [[Old]]"

private def rc_vocab(notes : Burl::Notes) : Burl::Recipe::Vocabulary
  Burl::Recipe::Vocabulary.of(notes)
end

describe "Burl::Recipe.step_reads" do
  # Predicted: line 2 reads as the built-in Rename, with its two words
  # "Rename" and "to"; line 3 reads as the verb note, with "Archive",
  # "both" and "and" -- the pattern's own words, not the values.
  it "gives each step's verb and the columns of the verb's own words" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Archive both", body: RC_VERB, format: "recipe")
      notes.create(nil, "Inbox")
      notes.create(nil, "Old")
      reads = Burl::Recipe.step_reads(RC_RECIPE, "recipe", rc_vocab(notes))
      reads.map(&.line).should eq([2, 3])
      reads[0].phrase.spec.try(&.name).should eq("note.retitle")
      reads[0].words.should eq([{2, 8}, {19, 21}])
      reads[1].phrase.note_id.should eq(verb.id)
      reads[1].words.should eq([{2, 9}, {10, 14}, {19, 22}])
    end
  end

  # Predicted: a line no verb reads, and an ambiguous or schedule line,
  # are not reads; nothing raises. A schedule is a Schedule: line, and an
  # old When schedule line, which the linter marks, reads as no step.
  it "leaves out a line no verb reads, a Schedule: line and an old When line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      body = "Recipe: r\n  Doc: Waters things.\n  Schedule: every day at 07:00\n  When every day at 07:00\n  Water the plants\n  Archive [[Old]]"
      reads = Burl::Recipe.step_reads(body, "recipe", rc_vocab(notes))
      reads.map(&.line).should eq([6])
    end
  end

  # Predicted (SCHEDULEHDR, Paul, 2026-11-28, "1 yes"): a leading Then
  # carries no meaning, so the step after it is the read, and the verb's
  # words are the step's, with Then not among them.
  it "reads the step after a leading Given, When, Then or And, keyword not in the verb's words" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      reads = Burl::Recipe.step_reads("Recipe: r\n  Then Archive [[Old]]", "recipe", rc_vocab(notes))
      reads.map(&.line).should eq([2])
      reads[0].words.should eq([{7, 14}])
    end
  end

  # Predicted: in a markdown note only the fence's lines are read, and
  # their line numbers are the note's.
  it "reads only the recipe fences of a markdown note, numbered as the note's lines" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Archive both", body: RC_VERB, format: "recipe")
      body = "Archive [[Old]] in prose\n\n```recipe\nArchive both [[A]] and [[B]]\n```"
      reads = Burl::Recipe.step_reads(body, "markdown", rc_vocab(notes))
      reads.map(&.line).should eq([4])
      reads[0].words.should eq([{0, 7}, {8, 12}, {19, 22}])
    end
  end

  # Predicted: a format with no steps has no reads.
  it "reads nothing in a todo.txt note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      Burl::Recipe.step_reads("Archive [[Old]]", "todotxt", rc_vocab(notes)).should be_empty
    end
  end
end

describe "Burl::Recipe.word_runs" do
  # Predicted: "Archive both" is one run (two words, one space between
  # them), "and" another, so one underline covers "Archive both".
  it "joins a read's adjacent words into runs" do
    words = [{2, 9}, {10, 14}, {19, 22}]
    Burl::Recipe.word_runs("  Archive both box and [[Old]]", words).should eq([{2, 14}, {19, 22}])
  end

  # Predicted: two words with a value between them stay two runs even
  # when the value is one character.
  it "keeps words apart when anything but spaces is between them" do
    Burl::Recipe.word_runs("a x b", [{0, 1}, {4, 5}]).should eq([{0, 1}, {4, 5}])
  end
end

describe "Burl::Recipe.call_list" do
  # Predicted: the verb note first, then the built-ins, each once,
  # though the built-in's line comes first (frame VL-02). The verb is
  # called twice and Rename used twice, so each must be listed once.
  it "lists verb notes first, then built-ins, each once in first-use order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Archive both", body: RC_VERB, format: "recipe")
      body = RC_RECIPE + "\n  Archive both [[A]] and [[B]]\n  Archive [[C]]\n  Rename [[D]] to \"D2\""
      list = Burl::Recipe.call_list(Burl::Recipe.step_reads(body, "recipe", rc_vocab(notes)))
      list.verbs.should eq([verb.id])
      list.built_ins.map(&.label).should eq(["Rename", "Archive"])
    end
  end
end

describe "Burl::Recipe.callers" do
  # Predicted: the recipe and the other verb note that call it, sorted
  # by title, each with whether it is a verb note; not the verb itself,
  # not an archived recipe, and not a markdown note's fence (USED BY
  # lists recipes and verbs, frame VL-03).
  it "lists the live recipes and verb notes whose steps call a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Archive both", body: RC_VERB, format: "recipe")
      notes.create(nil, "Tidy", body: RC_RECIPE, format: "recipe")
      notes.create(nil, "Archive four", format: "recipe",
        body: "Verb: Archive four {a: note} {b: note} {c: note} {d: note}\n  Doc: d\n  a: x\n  b: x\n  c: x\n  d: x\n  Archive both a and b\n  Archive both c and d")
      gone = notes.create(nil, "Old tidy", body: RC_RECIPE, format: "recipe")
      Burl::Archive.archive!(notes, gone.id)
      notes.create(nil, "Fence", body: "```recipe\nArchive both [[A]] and [[B]]\n```")
      notes.create(nil, "Unrelated", body: "Recipe: u\n  Archive [[X]]", format: "recipe")
      callers = Burl::Recipe.callers(notes, rc_vocab(notes), verb.id)
      callers.map { |(note, is_verb)| {note.title, is_verb} }.should eq([{"Archive four", true}, {"Tidy", false}])
    end
  end

  # Predicted: nothing calls a recipe, so a recipe has no callers.
  it "gives a recipe no callers" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Archive both", body: RC_VERB, format: "recipe")
      tidy = notes.create(nil, "Tidy", body: RC_RECIPE, format: "recipe")
      Burl::Recipe.callers(notes, rc_vocab(notes), tidy.id).should be_empty
    end
  end
end

require "./spec_helper"

# Epic RECIPES 2, slice 2: `Delete` of a place, of the text of a place or a
# note, of a note, and of each thing in a list (SPEC 4; note 2877). Each
# example says what was predicted.

private DE_PLAN = "Intro\n\n## Log\n\nold\n\n### Deep\nmore\n\n## Next\nkeep"

private def de_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

# The body of a note Plan after `steps` run on it. The preview is asked to
# write nothing, and the undo to give back the body under its lines' ids.
private def de_plan(steps : String, body : String = DE_PLAN, format : String = "markdown", fails : String? = nil) : String
  after = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Plan", format: format, body: body).id
    ids = notes.blocks.of(id).map(&.stable_id)
    run = de_run(notes, steps)
    run.preview
    notes.find(id).not_nil!.body.should eq body
    run.run!
    run.records.compact_map(&.reason).should eq(fails ? [fails] : [] of String)
    after = notes.find(id).not_nil!.body
    run.undo! unless after == body
    notes.find(id).not_nil!.body.should eq body
    notes.blocks.of(id).map(&.stable_id).should eq ids
  end
  after
end

describe "Delete" do
  # Predicted: the section goes with its subheading and one of the two
  # blank lines around it.
  it "takes a heading away with its section" do
    de_plan(%(  Delete heading named "Log" in [[Plan]])).should eq "Intro\n\n## Next\nkeep"
  end

  # Predicted: the heading stays, and what is under it goes, subheadings
  # included.
  it "empties a heading, a code block, a table and a note" do
    de_plan(%(  Delete text of heading named "Log" in [[Plan]])).should eq "Intro\n\n## Log\n\n## Next\nkeep"
    de_plan(%(  Delete text of code named "Setup" in [[Plan]]), "## Setup\n```sh\nls\npwd\n```\nend").should eq "## Setup\n```sh\n```\nend"
    de_plan(%(  Delete text of table named "T" in [[Plan]]), "## T\n| A |\n|---|\n| 1 |\n| 2 |").should eq "## T\n| A |\n|---|"
    de_plan("  Delete text of [[Plan]]").should eq ""
  end

  it "takes away a line, a code block and a table" do
    de_plan(%(  Delete line like "Draft: *" in [[Plan]]), "a\nDraft: x\nb").should eq "a\nb"
    de_plan(%(  Delete code named "Setup" in [[Plan]]), "## Setup\n```sh\nls\n```\nend").should eq "## Setup\nend"
    de_plan(%(  Delete table named "T" in [[Plan]]), "## T\n\n| A |\n|---|\n| 1 |\n\nend").should eq "## T\n\nend"
  end

  # Predicted: as Move does, a task takes the lines indented under it.
  it "takes a task away with its subtasks" do
    de_plan(%(  Delete task like "Call*" in [[Plan]]), "Buy milk\nCall Ana\n  Find the number\nPay rent", "todotxt")
      .should eq "Buy milk\nPay rent"
  end

  it "stops at a place that is not there, and at the text of a line" do
    de_plan(%(  Delete text of line like "keep" in [[Plan]]),
      fails: "A line is its text; write Delete line, without text of, to take it away").should eq DE_PLAN
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", format: "markdown", body: DE_PLAN)
      run = de_run(notes, %(  Delete heading named "Gone" in [[Plan]]))
      run.run!
      run.records.compact_map(&.reason).size.should eq 1
    end
  end

  # Predicted: a heading and one inside it, both in the list, go in one
  # write, and so do a task and its subtask.
  it "deletes each thing in a list once" do
    de_plan("  Find heading like \"*\" in [[Plan]] as old\n  Delete old").should eq "Intro\n"
    de_plan("  Find line like \"Draft*\" in [[Plan]] as drafts\n  Delete drafts", "Draft 1\na\nDraft 2").should eq "a"
    de_plan("  Tasks of [[Plan]] as all\n  Delete all", "Call\n  Find the number\nPay", "todotxt").should eq ""
  end

  # Predicted: the list is found by its lines' ids, though the step before
  # changed their words.
  it "deletes the tasks of a list an earlier step changed" do
    de_plan("  Tasks of [[Plan]] with status \"open\" as late\n  Set due of late to \"2026-12-24\"\n  Delete late",
      "Call Ana\nBuy milk\nx Old", "todotxt").should eq "x Old"
  end

  # Predicted: one step and one write, however long the list is. One item at a
  # time, it stopped past 1,000.
  it "deletes a long list in one step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: Array.new(1500) { |i| "Draft #{i}" }.join('\n') + "\nkeep").id
      run = de_run(notes, "  Find line like \"Draft*\" in [[Plan]] as drafts\n  Delete drafts")
      run.run!
      run.records.compact_map(&.reason).should be_empty
      run.records.size.should eq 2
      notes.find(id).not_nil!.body.should eq "keep"
    end
  end

  # Predicted: the preview names each thing that would go, one inside another
  # with it and not again, and each note's body once.
  it "deletes from several notes at once, and names each thing first" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      home = notes.create(nil, "Home").id
      a = notes.create(home, "A", format: "markdown", body: "Draft 1\n\n## Log\nold\n\n### Deep\nmore").id
      b = notes.create(home, "B", format: "markdown", body: "## Log\n\nend").id
      run = de_run(notes, "  Notes of [[Home]] as pages\n  Find heading in pages as old\n  Delete old")
      changes = run.preview.flat_map(&.changes)
      changes.select(&.field.== "deleted").map { |change| {change.note_id, change.before} }.should eq [{a, "Log"}, {b, "Log"}]
      changes.select(&.field.== "body").map(&.note_id).sort!.should eq [a, b].sort
      run.run!
      {a, b}.map { |id| notes.find(id).not_nil!.body }.should eq({"Draft 1\n", ""})
      run.undo!
      {a, b}.map { |id| notes.find(id).not_nil!.body }.should eq({"Draft 1\n\n## Log\nold\n\n### Deep\nmore", "## Log\n\nend"})
    end
  end

  # Predicted: B's heading asks something, so A keeps its own too.
  it "deletes all of a list or none of it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      home = notes.create(nil, "Home").id
      a = notes.create(home, "A", format: "markdown", body: "## Old\nx").id
      b = notes.create(home, "B", format: "markdown", body: "## Ship it? {single}\n\n- [ ] Yes").id
      run = de_run(notes, "  Notes of [[Home]] as pages\n  Find heading in pages as old\n  Delete old")
      run.run!
      run.records.compact_map(&.reason).should eq ["B has the question \"Ship it?\", and a recipe does not change a question"]
      {a, b}.map { |id| notes.find(id).not_nil!.body }.should eq({"## Old\nx", "## Ship it? {single}\n\n- [ ] Yes"})
    end
  end

  # Predicted: as `Delete line like ...` in it is stopped, so is a list.
  it "deletes no list from a recipe or a rich text note" do
    {"recipe", "richtext"}.each do |format|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        id = notes.create(nil, "Plan", format: format, body: "Draft one\nkeep").id
        body = notes.find(id).not_nil!.body
        {"  Find line like \"Draft*\" in [[Plan]] as old\n  Delete old", "  Delete line like \"Draft*\" in [[Plan]]"}.each do |steps|
          run = de_run(notes, steps)
          run.run!
          run.records.compact_map(&.reason).map(&.ends_with?("text is deleted from a markdown, todo.txt, plain or code note")).should eq [true]
          notes.find(id).not_nil!.body.should eq body
        end
      end
    end
  end

  it "deletes the code blocks of a list" do
    de_plan("  Find code in [[Plan]] as blocks\n  Delete blocks", "a\n```sh\nls\n```\nb\n```\nx\n```\nc").should eq "a\nb\nc"
  end

  # Predicted: a list that holds one thing, and one that holds none.
  it "deletes a list of one, and does nothing with an empty list" do
    de_plan("  Find line like \"Draft*\" in [[Plan]] as drafts\n  Delete drafts", "Draft 1\na").should eq "a"
    de_plan("  Find line like \"None*\" in [[Plan]] as drafts\n  Delete drafts", "Draft 1\na").should eq "Draft 1\na"
  end

  # Predicted: the note goes to Deleted with its child, and undo puts it
  # back in its place. Deleted again, it is left there.
  it "moves a note to Deleted, and back" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      old = notes.create(box, "Old").id
      under = notes.create(old, "Under").id
      run = de_run(notes, "  Delete [[Old]]")
      run.preview.flat_map(&.changes).map(&.field).should eq ["parent"]
      Burl::Deleted.deleted?(notes, old).should be_false
      run.run!
      {old, under}.each { |id| Burl::Deleted.deleted?(notes, id).should be_true }
      run.undo!
      {old, under}.each { |id| Burl::Deleted.deleted?(notes, id).should be_false }
      notes.find(old).not_nil!.parent_id.should eq box

      args = Burl::Verbs::Args.new(JSON.parse(%({"n":#{old}})))
      verb = Burl::Verbs.find("delete.note").not_nil!
      verb.run(notes, args)
      verb.preview(notes, args).changes.should be_empty
      # A recipe skips a step with nothing to change, so this calls the step
      # itself: a second delete does nothing, and so does its undo.
      again = verb.run(notes, args)
      verb.undo(notes, again.undo)
      Burl::Deleted.deleted?(notes, old).should be_true
    end
  end

  # Predicted: Under goes with Old, so the second step finds it in Deleted,
  # writes nothing and stops nothing. The undo brings both back.
  it "leaves a note that went with the one above it, and goes on" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      old = notes.create(nil, "Old").id
      under = notes.create(old, "Under").id
      last = notes.create(nil, "Last").id
      run = de_run(notes, "  Delete [[Old]]\n  Delete [[Under]]\n  Delete [[Last]]")
      run.run!
      run.records.compact_map(&.reason).should be_empty
      {old, under, last}.each { |id| Burl::Deleted.deleted?(notes, id).should be_true }
      notes.find(under).not_nil!.parent_id.should eq old
      run.undo!
      {old, under, last}.each { |id| Burl::Deleted.deleted?(notes, id).should be_false }
    end
  end

  it "deletes each note of a list, and refuses the Deleted section" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      ids = {"One", "Two"}.map { |title| notes.create(box, title).id }
      de_run(notes, "  Notes of [[Box]] as old\n  Delete old").run!
      ids.each { |id| Burl::Deleted.deleted?(notes, id).should be_true }
      section = notes.deleted_section!.id
      expect_raises(Burl::Verbs::Refused, "Deleted is where deleted notes go, so it cannot be deleted") do
        Burl::Verbs.find("delete.note").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"n":#{section}}))))
      end
    end
  end

  it "leaves an archived note's text alone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: DE_PLAN).id
      args = Burl::Verbs::Args.new(JSON.parse(%({"id":#{id},"n":#{id}})))
      Burl::Verbs.find("note.archive").not_nil!.run(notes, args)
      expect_raises(Burl::Verbs::Refused, "Plan is archived, so it is read-only") do
        Burl::Verbs.find("delete.text_note").not_nil!.run(notes, args)
      end
    end
  end

  it "is offered as one Delete for a thing or a list, and one for a list of notes" do
    with_test_db do |db|
      offers = Burl::Recipe::Complete.steps("Delete", Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db)))
      offers.map(&.signature.pattern).select(&.starts_with?("Delete")).should eq ["Delete {p: text}", "Delete {t: notes}"]
    end
  end
end

# A note Pay with a table under Notes, a recipe that reads it by name, and
# the changes `steps` are previewed as making to a table.
private def de_reader(steps : String, &) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    pay = notes.create(nil, "Pay", body: "## Notes\n| Task | Date |\n|---|---|\n| Call | 2026-12-08 |\n\nend")
    heading = notes.blocks.of(pay.id).first.stable_id
    reader = notes.create(nil, "Weekly", format: "recipe",
      body: %(Recipe: Weekly\n  Find table named "Notes::#{heading}" in [[Pay]] as filed))
    run = de_run(notes, steps)
    changes = run.preview.flat_map(&.changes)
    run.run!
    marks = Burl::Recipe.lint(notes.find(reader.id).not_nil!.body, "recipe", Burl::Recipe::Vocabulary.of(notes), reader.id)
    yield changes.select(&.field.== "table").map { |change| {change.before, change.after} }, marks.map(&.message)
  end
end

describe "a step that takes away a table a recipe reads" do
  # Predicted: the preview names the recipe, and the recipe is marked once
  # the step has run.
  it "names the recipe in the preview, and leaves it marked" do
    gone = "Weekly reads the table Notes in Pay, which is gone."
    { %(  Delete heading named "Notes" in [[Pay]]) => gone,
     %(  Delete table named "Notes" in [[Pay]])   => "Notes has no table under it.",
     %(  Delete text of [[Pay]])                  => gone,
     %(  Replace text of [[Pay]] with "Paid")     => gone }.each do |steps, mark|
      de_reader(steps) do |tables, marks|
        tables.should eq [{"Notes", "Weekly"}]
        marks.should eq [mark]
      end
    end
  end

  # Predicted: a table that loses its rows is still there to read, and a
  # line beside it is no part of it.
  it "names none while the recipe still finds its table" do
    { %(  Delete text of table named "Notes" in [[Pay]]), %(  Delete line like "end" in [[Pay]]) }.each do |steps|
      de_reader(steps) do |tables, marks|
        tables.should be_empty
        marks.should be_empty
      end
    end
  end
end

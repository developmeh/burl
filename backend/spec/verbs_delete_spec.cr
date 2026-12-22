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

  it "is offered as one Delete for a thing, and one for a list" do
    with_test_db do |db|
      offers = Burl::Recipe::Complete.steps("Delete", Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db)))
      offers.map(&.signature.pattern).select(&.starts_with?("Delete")).should eq ["Delete {p: text}", "Delete {t: tasks}"]
    end
  end
end

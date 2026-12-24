require "./spec_helper"

# Note 2943 (Paul, 2026-12-22): `or skip` at the end of a step that names a
# place. It covers one case, the thing is not in the note. The step writes
# nothing and the run goes on. Each example says what was predicted.

private PLAN = "Intro\n\n## Log\nold\n\nkeep"

private record Ran, body : String, reasons : Array(String), outcomes : Array(String),
  preview : Array(String?), status : String

private def recipe_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).reject(&.info).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 23))
end

# `steps` previewed and run on a note Plan.
private def on_plan(steps : String, body : String = PLAN, format : String = "markdown") : Ran
  ran = nil.as(Ran?)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Plan", format: format, body: body).id
    run = recipe_run(notes, steps)
    preview = run.preview.map(&.reason)
    notes.find(id).not_nil!.body.should eq body
    run.run!
    ran = Ran.new(notes.find(id).not_nil!.body, run.records.compact_map(&.reason),
      run.records.map(&.outcome.to_s), preview, run.status.to_s)
  end
  ran.not_nil!
end

private def marks(steps : String, body : String = PLAN) : Array({String, Bool})
  found = [] of {String, Bool}
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Plan", format: "markdown", body: body)
    text = "Recipe: R\n#{steps}"
    recipe = notes.create(nil, "R", body: text, format: "recipe")
    found = Burl::Recipe.marks(text, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).map { |i| {i.message, i.info} }
  end
  found
end

private GONE = "skipped: Plan has no heading named Status"

describe "or skip" do
  # Predicted: nothing is written, the step reads Skipped, the next one runs.
  it "skips a step whose heading is not there, and goes on" do
    ran = on_plan(%(  Delete text of heading named "Status" in [[Plan]] or skip\n  Add text "after" to [[Plan]]))
    ran.body.should eq "#{PLAN}\nafter"
    ran.reasons.should eq [GONE]
    ran.outcomes.should eq ["Skipped", "Written"]
    ran.status.should eq "Done"
    ran.preview.first.should eq GONE
  end

  it "skips for every step that names a place" do
    [
      %(  Delete heading named "Status" in [[Plan]] or skip),
      %(  Delete text of heading named "Status" in [[Plan]] or skip),
      %(  Replace heading named "Status" in [[Plan]] with "x" or skip),
      %(  Replace text of heading named "Status" in [[Plan]] with "x" or skip),
      %(  Add text "x" to heading named "Status" in [[Plan]] or skip),
      %(  Add text "x" before heading named "Status" in [[Plan]] or skip),
      %(  Add text "x" after heading named "Status" in [[Plan]] or skip),
      %(  Add remark "x" to heading named "Status" in [[Plan]] or skip),
    ].each do |step|
      ran = on_plan(step)
      {step, ran.reasons, ran.body}.should eq({step, [GONE], PLAN})
    end
  end

  it "takes a colon after it, for text under the step" do
    ran = on_plan(%(  Add text to heading named "Status" in [[Plan]] or skip:\n    """\n    x\n    """))
    ran.reasons.should eq [GONE]
  end

  # Predicted: the table's name finds no heading, so the rows stay out.
  it "skips a table that is not there" do
    ran = on_plan(%(  Declare "a" as row\n  Add a row to table named "Hits" in [[Plan]] from row or skip))
    ran.outcomes.last.should eq "Skipped"
    ran.reasons.last.should start_with "skipped: "
    ran.body.should eq PLAN
  end

  it "skips a move whose heading is not there" do
    ran = on_plan(%(  Tasks of [[Plan]] as all\n  Move all to heading named "Status" in [[Plan]] or skip),
      "## Log\n- [ ] one")
    ran.outcomes.should eq ["Read", "Skipped"]
    ran.reasons.should eq [GONE]
  end

  it "says what a query and a type alone did not find" do
    on_plan(%(  Delete "h2[Status]" in [[Plan]] or skip)).reasons.should eq [%(skipped: Plan has no "h2[Status]")]
    on_plan(%(  Delete code in [[Plan]] or skip)).reasons.should eq ["skipped: Plan has no code block"]
  end

  # Predicted: the line is there when the recipe is compiled and gone by the
  # time the second step runs.
  it "skips a name whose thing is gone" do
    ran = on_plan(%(  Find line like "old" in [[Plan]] as was\n  Delete was\n  Replace was with "x" or skip))
    ran.body.should eq "Intro\n\n## Log\n\nkeep"
    ran.outcomes.should eq ["Read", "Written", "Skipped"]
  end

  it "skips a name that holds nothing" do
    ran = on_plan(%(  Find line like "none" in [[Plan]] as was\n  Replace was with "x" or skip))
    ran.outcomes.should eq ["Read", "Skipped"]
    ran.body.should eq PLAN
  end

  it "still stops at two things that fit" do
    ran = on_plan(%(  Delete heading named "Log" in [[Plan]] or skip), "## Log\na\n\n## Log\nb")
    ran.status.should eq "Failed"
    ran.reasons.should eq [%(there are 2 of heading named "Log" in Plan; say which one)]
  end

  it "still stops at a question and at an archived note" do
    ran = on_plan(%(  Delete heading named "Ship?" in [[Plan]] or skip), "## Ship? {single}\n\n- [ ] Yes")
    ran.status.should eq "Failed"
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: PLAN).id
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{id}}))))
      run = recipe_run(notes, %(  Delete heading named "Log" in [[Plan]] or skip))
      run.run!
      run.status.to_s.should eq "Failed"
    end
  end

  it "stops without it, as before" do
    ran = on_plan(%(  Delete heading named "Status" in [[Plan]]))
    ran.status.should eq "Failed"
    ran.reasons.should eq [%(there is no heading named "Status" in Plan)]
  end

  it "writes as ever when the thing is there" do
    ran = on_plan(%(  Delete text of heading named "Log" in [[Plan]] or skip))
    ran.body.should eq "Intro\n\n## Log"
    ran.reasons.should be_empty
  end

  # Predicted: a gray note where the step would otherwise say it stops.
  it "marks a name that finds nothing in gray" do
    marks(%(  Delete heading named "Status" in [[Plan]] or skip))
      .should eq [{"There is no heading named \"Status\" in Plan now, so this step is skipped.", true}]
  end

  it "marks a table that is not there in gray" do
    found = marks(%(  Declare "a" as row\n  Add a row to table named "Hits" in [[Plan]] from row or skip))
    found.map(&.[1]).should eq [true]
  end

  it "marks or skip on a step that names no place" do
    found = marks(%(  Archive [[Plan]] or skip)).reject(&.[1])
    found.should eq [{"This step takes no \"or skip\". It goes on a step that names a place in a note.", false}]
  end

  it "says why on a delete of a found list" do
    found = marks(%(  Find line like "old" in [[Plan]] as was\n  Delete was or skip)).reject(&.[1])
    found.should eq [{"Delete of a list takes no \"or skip\": an empty list already deletes nothing.", false}]
  end

  # Predicted: burl's own verb for rows from tasks passes it to its steps.
  it "passes it to the steps of burl's own list verbs" do
    ran = on_plan(%(  Tasks of [[Plan]] as all\n  Add rows to table named "Hits" in [[Plan]] from all or skip),
      "## Log\n- [ ] one")
    ran.status.should eq "Done"
    ran.body.should eq "## Log\n- [ ] one"
  end

  it "offers the words after a step that can skip" do
    with_test_db do |db|
      vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
      step = %(Delete heading named "Log" in [[Plan]])
      {"or", "or ", "or s", "or ski"}.each do |typed|
        found = Burl::Recipe::Complete.or_skip("#{step} #{typed}", vocabulary).not_nil!
        {found[0], found[1].signature.pattern}.should eq({step.size + 1, "or skip"})
      end
      {step, "#{step} or skip", "#{step} and", %(Archive [[Plan]] or), "Rows from pages taking \"h2\" or"}.each do |typed|
        {typed, Burl::Recipe::Complete.or_skip(typed, vocabulary)}.should eq({typed, nil})
      end
    end
  end

  it "offers it in the agent's step list" do
    with_test_db do |db|
      vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
      offers = Burl::Recipe::Complete.steps("Delete", vocabulary)
      offers.select { |o| o.signature.skippable? }.map(&.signature.pattern).should contain "Delete {p: text}"
      offers.reject { |o| o.signature.skippable? }.map(&.signature.pattern).should contain "Delete {t: notes}"
    end
  end
end

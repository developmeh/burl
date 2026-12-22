require "./spec_helper"

# Epic RECIPES 2, slice 4: `Add remark {t: text} to {p: text}` (SPEC 4; note
# 2898). Each example says what was predicted.

private RA_PLAN = "Intro\n\n## Log\n\n- [ ] Call Ana\n- [ ] Pay rent"

private def ra_run(notes : Burl::Notes, steps : String, title : String? = "R") : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22), title: title)
end

private def ra_said(notes : Burl::Notes, id : Int64) : Array({String, String})
  notes.annotations(id).map { |remark| {remark.line_text, remark.text} }
end

describe "Add remark" do
  # Predicted: one remark on the task's line, the body untouched, and the
  # undo takes the remark away.
  it "puts a remark on the line a place names, and the undo removes it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: RA_PLAN).id
      run = ra_run(notes, %(  Add remark "Ask on {today}" to task like "Pay*" in [[Plan]]))
      run.preview.flat_map(&.changes).map { |change| {change.note_id, change.field, change.line, change.after} }
        .should eq [{id, "remark", 5, "Ask on 2026-12-22"}]
      ra_said(notes, id).should be_empty
      run.run!
      run.records.compact_map(&.reason).should be_empty
      ra_said(notes, id).should eq [{"- [ ] Pay rent", "Ask on 2026-12-22"}]
      notes.find(id).not_nil!.body.should eq RA_PLAN
      run.undo!
      ra_said(notes, id).should be_empty
    end
  end

  # Predicted: a heading's own line, and a name that holds one thing.
  it "takes a heading, and a name that holds one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: RA_PLAN).id
      run = ra_run(notes, %(  Add remark "Old" to heading named "Log" in [[Plan]]\n) +
                          %(  Find task like "Call*" in [[Plan]] as calls\n  Add remark "Today" to calls))
      run.run!
      run.records.compact_map(&.reason).should be_empty
      ra_said(notes, id).sort.should eq [{"## Log", "Old"}, {"- [ ] Call Ana", "Today"}].sort
    end
  end

  # Predicted: a remark a value fills in is only text. The link in the line
  # holds its note's id, which the app hides in a note and not in a remark, so
  # the remark has the link as it reads.
  it "adds what a value says as text, braces and links included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "todotxt", body: "See {today} and [[Plan]]").id
      run = ra_run(notes, %(  Find task in [[Plan]] as t\n  Decompose t as one and others\n  Add remark "{one.text}" to t))
      run.run!
      run.records.compact_map(&.reason).should be_empty
      line = notes.blocks.of(id).first.text
      line.should contain "[[Plan::"
      ra_said(notes, id).should eq [{line, "See {today} and [[Plan]]"}]
    end
  end

  it "stops for no text, an archived note and a place that is not there" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: RA_PLAN).id
      { %(  Add remark " " to heading named "Log" in [[Plan]])  => "there is no text to add",
       %(  Add remark "x" to heading named "Gone" in [[Plan]]) => "there is no heading named \"Gone\" in Plan" }.each do |steps, reason|
        run = ra_run(notes, steps)
        run.run!
        run.records.compact_map(&.reason).should eq [reason]
      end
      line = notes.blocks.of(id)[2].stable_id
      Burl::Archive.archive!(notes, id)
      args = Burl::Verbs::Args.new(JSON.parse({"t" => "x", "p" => {"note" => id, "kind" => "heading", "line" => line,
                                                                   "lines" => [line], "inside" => [] of String}}.to_json))
      expect_raises(Burl::Verbs::Refused, "Plan is archived, so it is read-only") { Burl::Verbs.find("remark.add").not_nil!.run(notes, args) }
      ra_said(notes, id).should be_empty
    end
  end

  # Predicted: a remark under a person's name is how that person rules, so
  # none a recipe writes has it, pressed or on a schedule; and a recipe
  # titled as a person is still a recipe (burl-coordinator, 2026-12-22).
  it "is by the recipe, whoever runs it" do
    with_test_db do |db|
      person = Burl::Attribution.person("ui")
      notes = Burl::Notes.new(db.db, writer: person)
      id = notes.create(nil, "Plan", format: "markdown", body: RA_PLAN).id
      step = %(  Add remark "x" to heading named "Log" in [[Plan]])
      {"Weekly", person.author, Burl::DeviceId.current}.each { |title| ra_run(notes, step, title).run! }
      ra_run(notes, step, nil).run!
      authors = notes.annotations(id).map(&.author)
      authors.should eq ["recipe Weekly", "recipe #{person.author}", "recipe #{Burl::DeviceId.current}", "recipe"]
      authors.any? { |author| Burl::DeviceId.shaped?(author) }.should be_false
    end
  end

  # Predicted: an assistant reads the remarks on a note it obeys, so none is
  # added there (burl-coordinator, 2026-12-22).
  it "adds none to a note that has guidance" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: RA_PLAN).id
      Burl::Guidance.new(db.db).set(id, ["Be brief."])
      run = ra_run(notes, %(  Add remark "x" to heading named "Log" in [[Plan]]))
      run.run!
      run.records.compact_map(&.reason).should eq ["Plan has guidance, so a recipe cannot add a remark to it"]
      ra_said(notes, id).should be_empty
    end
  end
end

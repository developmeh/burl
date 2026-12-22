require "./spec_helper"

# Epic RECIPES 2: a recipe changes no question that is in a note, and answers
# none (burl-coordinator, 2026-12-22; note 2898). An answer is a ticked
# option under a heading marked {single} or {multi}, and the lanes act on it
# as the person's word. The note is compared as it was before the step and
# as it would be after. Each example says what was predicted.

private QK_OPEN = "Intro\n\n## Which color? {single}\n\n- [ ] Red\n- [ ] Blue"
private QK_DONE = "Intro\n\n## Which color? {single}\n\n- [x] Red\n- [ ] Blue\n\n## Next\nkeep"

private QK_CHANGES = "Plan has the question \"Which color?\", and a recipe does not change a question"

private def qk_answers(title : String) : String
  "Plan would have the question \"#{title}\" answered, and a recipe does not answer a question"
end

private def qk_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22))
end

# Note Plan's body after `steps`, and why they stopped, if they did.
private def qk_plan(steps : String, body : String) : {String, Array(String)}
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Plan", format: "markdown", body: body).id
    run = qk_run(notes, steps)
    run.run!
    return {notes.find(id).not_nil!.body, run.records.compact_map(&.reason)}
  end
  {"", [] of String}
end

private def qk_stops(steps : String, body : String, reason : String) : Nil
  qk_plan(steps, body).should eq({body, [reason]})
end

describe "A question in a note a recipe writes to" do
  # Predicted: the ticked line would be the question's third option, and
  # its answer.
  it "gets no new option, ticked or not, from Add text" do
    qk_stops(%(  Add text "- [x] Green" to [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Add text "- [ ] Green" to [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Add text "- [x] Green" after line like "*Red" in [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Add text "- [x] Green" to heading like "Which*" in [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Add text "Well?" before line like "*Red" in [[Plan]]), QK_OPEN, QK_CHANGES)
  end

  # Predicted: neither a tick written nor one taken away, and the heading
  # that asks is a line of the question.
  it "keeps its heading and its options from Replace" do
    qk_stops(%(  Replace line like "*Blue" in [[Plan]] with "- [x] Blue"), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Replace line like "*Red" in [[Plan]] with "- [ ] Red"), QK_DONE, QK_CHANGES)
    qk_stops(%(  Replace line like "*Which*" in [[Plan]] with literal "## Which one? {single}"), QK_DONE, QK_CHANGES)
    qk_stops(%(  Replace line like "*Which*" in [[Plan]] with "## Which color?"), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Replace text of heading like "Which*" in [[Plan]] with "Nothing"), QK_DONE, QK_CHANGES)
    qk_stops(%(  Replace text of [[Plan]] with "Nothing"), QK_DONE, QK_CHANGES)
  end

  it "is not taken away by Delete, in part or whole" do
    qk_stops(%(  Delete line like "*Red" in [[Plan]]), QK_DONE, QK_CHANGES)
    qk_stops(%(  Delete line like "*Which*" in [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Delete heading like "Which*" in [[Plan]]), QK_DONE, QK_CHANGES)
    qk_stops(%(  Delete text of heading like "Which*" in [[Plan]]), QK_DONE, QK_CHANGES)
    qk_stops(%(  Delete text of [[Plan]]), QK_OPEN, QK_CHANGES)
  end

  # Predicted: a box or a line under the last option belongs to the question
  # as one under the first does, though it is no option and no answer: a
  # person who reads the note sees it there (security-coordinator,
  # 2026-12-22).
  it "keeps what stands under its options, the last one too" do
    nested = "## Which color? {single}\n\n- [ ] Red\n  - [ ] Dark\n- [ ] Blue\n  - [ ] Light\n\n## Next"
    {"Dark", "Light"}.each do |under|
      qk_stops(%(  Delete line like "*#{under}" in [[Plan]]), nested, QK_CHANGES)
      qk_stops(%(  Replace line like "*#{under}" in [[Plan]] with "  - [x] #{under}"), nested, QK_CHANGES)
    end
    qk_stops(%(  Add text "  - [x] Sky" after line like "*Blue" in [[Plan]]), QK_OPEN, QK_CHANGES)
    qk_stops(%(  Add text "or none" after line like "*Blue" in [[Plan]]), QK_OPEN, QK_CHANGES)
  end

  # Predicted: a fence above it would make it code, and no question.
  it "is not hidden in a code block" do
    qk_stops(%(  Add text "```" before line like "Intro" in [[Plan]]), QK_OPEN, QK_CHANGES)
  end

  # Predicted: the rest of the note is written as ever, the question's lines
  # moving down with it.
  it "does not stop a write beside it" do
    qk_plan(%(  Add text "More" after line like "Intro" in [[Plan]]\n  Replace line like "keep" in [[Plan]] with "kept"), QK_DONE)
      .should eq({"Intro\nMore\n\n## Which color? {single}\n\n- [x] Red\n- [ ] Blue\n\n## Next\nkept", [] of String})
  end

  # Predicted: its options are its answer and no tasks.
  it "gives its options to no step as tasks" do
    body = "- [ ] Call Ana\n\n#{QK_OPEN}"
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", format: "markdown", body: body)
      run = qk_run(notes, "  Find task in [[Plan]] as found\n  Tasks of [[Plan]] as all")
      run.run!
      {"found", "all"}.each { |name| run.bindings[name].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Call Ana"] }
    end
  end
end

describe "A question a recipe writes" do
  # Predicted: asked, and nothing answered.
  it "is added when none of its options is ticked" do
    added = "  Add text to [[Plan]] with literal:\n    \"\"\"\n    ## Ship it? {single}\n\n    - [ ] Yes\n    - [ ] No\n    \"\"\""
    qk_plan(added, "Intro").should eq({"Intro\n\n## Ship it? {single}\n\n- [ ] Yes\n- [ ] No", [] of String})
  end

  it "is not added with an answer" do
    added = "  Add text to [[Plan]] with literal:\n    \"\"\"\n    ## Ship it? {single}\n\n    - [x] Yes\n    - [ ] No\n    \"\"\""
    qk_stops(added, "Intro", qk_answers("Ship it?"))
    under = "  Add text to [[Plan]] with literal:\n    \"\"\"\n    ## Ship it? {single}\n\n    - [ ] Yes\n      - [x] Tests pass\n    - [ ] No\n    \"\"\""
    qk_stops(under, "Intro", qk_answers("Ship it?"))
  end

  # Predicted: no tick is written and no question changed, and the note
  # would hold an answered one all the same.
  it "is not made of ticks that were there" do
    qk_stops(%(  Add text "## Ship it? {multi}" before line like "*Tests pass" in [[Plan]] with literal), "- [x] Tests pass", qk_answers("Ship it?"))
    qk_stops(%(  Replace line like "## Checks" in [[Plan]] with literal "## Ship it? {multi}"), "## Checks\n\n- [x] Tests pass", qk_answers("Ship it?"))
  end

  # Predicted: the heading alone is written, and then holds the question the
  # second step would answer.
  it "is not answered by a later step" do
    steps = %(  Add text "## Ship it? {single}" to [[Plan]] with literal\n  Add text "- [x] Yes" to [[Plan]])
    qk_plan(steps, "Intro").should eq({"Intro\n## Ship it? {single}",
                                       ["Plan has the question \"Ship it?\", and a recipe does not change a question"]})
  end

  # Predicted: a preview says what the run would.
  it "stops the preview as it stops the run" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", format: "markdown", body: QK_OPEN)
    end
  end
end

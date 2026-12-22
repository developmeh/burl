require "./spec_helper"

# Epic RECIPES 2, slice 2: `Replace` a place, and `Replace text of` a place
# or a note, with a quote, a text block or a code fence (SPEC 4; note 2877).
# Each example says what was predicted.

private TR_PLAN = "Intro\n\n## Log\n\none\ntwo\nthree\n\n## Next\nkeep"

private def tr_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

private def tr_under(step : String, *lines : String) : String
  "  #{step}\n" + lines.map { |line| "    #{line}" }.join('\n')
end

# Note Plan's body after `steps`, and which of its lines had their ids
# before. The preview is asked to write nothing, and the undo to give the
# body and its ids back.
private def tr_plan(steps : String, body : String = TR_PLAN, format : String = "markdown",
                    fails : String? = nil) : {String, Array(String)}
  after, kept = "", [] of String
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Plan", format: format, body: body).id
    ids = notes.blocks.of(id).map(&.stable_id)
    run = tr_run(notes, steps)
    run.preview
    notes.find(id).not_nil!.body.should eq body
    run.run!
    run.records.compact_map(&.reason).should eq(fails ? [fails] : [] of String)
    after = notes.find(id).not_nil!.body
    kept = notes.blocks.of(id).select { |line| ids.includes?(line.stable_id) }.map(&.text)
    run.undo! unless after == body
    notes.find(id).not_nil!.body.should eq body
    notes.blocks.of(id).map(&.stable_id).should eq ids
  end
  {after, kept}
end

describe "Replace" do
  # Predicted: the heading and the blank line under it stay, and each line
  # that says the same keeps its id.
  it "replaces what is under a heading, and keeps the ids of the lines that stay" do
    after, kept = tr_plan(tr_under(%(Replace text of heading named "Log" in [[Plan]] with:), %("""), "one", "new", "three", %(""")))
    after.should eq "Intro\n\n## Log\n\none\nnew\nthree\n\n## Next\nkeep"
    kept.should eq ["Intro", "", "## Log", "", "one", "three", "", "## Next", "keep"]
  end

  # Predicted: the line that names the thing is typed over, so it keeps its
  # id.
  it "replaces a line, and a heading with its section" do
    after, kept = tr_plan(%(  Replace line like "two" in [[Plan]] with "2"))
    after.should eq TR_PLAN.sub("two", "2")
    kept.size.should eq 10
    after, kept = tr_plan(tr_under(%(Replace heading named "Log" in [[Plan]] with:), %("""), "## Diary", "none", %(""")))
    after.should eq "Intro\n\n## Diary\nnone\n\n## Next\nkeep"
    kept.should contain "## Diary"
  end

  # Predicted: with no heading at its start, the new text is new lines, so
  # nothing is taken for the old heading.
  it "gives a heading's id to a heading only" do
    after, kept = tr_plan(%(  Replace heading named "Log" in [[Plan]] with "none"))
    after.should eq "Intro\n\nnone\n\n## Next\nkeep"
    kept.should_not contain "none"
  end

  # Predicted: the recipe is marked and does not run, and the step called by
  # itself stops too.
  it "is marked for the text of a table, which is its rows, and stops there" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", format: "markdown", body: "## T\n| A |\n|---|\n| 1 |")
      body = "Recipe: R\n  Replace text of table named \"T\" in [[Plan]] with \"x\""
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).map(&.message)
        .should eq ["A table holds rows, not text. Write Replace rows of table named \"...\" in a note, with the rows."]
      ids = notes.blocks.of(plan.id).map(&.stable_id)
      spot = BurlRecipe::Run::Spot.new(plan.id, BurlRecipe::Kind::Rows, ids[1], ids[1..], ids[3..])
      args = Burl::Verbs::Args.new(JSON.parse({"p" => spot.to_json_any, "t" => "x"}.to_json))
      expect_raises(Burl::Verbs::Refused, "what is in a table is its rows") do
        Burl::Verbs.find("text.replace_text").not_nil!.run(notes, args)
      end
      notes.find(plan.id).not_nil!.body.should eq "## T\n| A |\n|---|\n| 1 |"
    end
  end

  it "replaces a whole note's text" do
    tr_plan(%(  Replace text of [[Plan]] with "All done"))[0].should eq "All done"
  end

  # Predicted: inside a code block the fence and its language stay, and a
  # fence under the step goes in without its own.
  it "replaces the text of a code block, and the block" do
    code = "## Setup\n```sh\nls\n```\nend"
    tr_plan(tr_under(%(Replace text of code named "Setup" in [[Plan]] with:), "```", "pwd {x}", "```"), code)[0]
      .should eq "## Setup\n```sh\npwd {x}\n```\nend"
    tr_plan(tr_under(%(Replace code named "Setup" in [[Plan]] with:), "```js", "go()", "```"), code)[0]
      .should eq "## Setup\n```js\ngo()\n```\nend"
  end

  # Predicted: a section with nothing in it gets the text under its heading.
  it "fills an empty section" do
    tr_plan(%(  Replace text of heading named "A" in [[Plan]] with "x"), "## A\n## B")[0].should eq "## A\nx\n## B"
  end

  # Predicted: a task keeps its box, its priority and its dates, and its
  # subtasks stay under it.
  it "replaces a task's text" do
    step = %(  Replace text of task like "Call*" in [[Plan]] with "Write Ben +home")
    tr_plan(step, "(A) 2026-12-01 Call Ana\n  Find the number", "todotxt")[0]
      .should eq "(A) 2026-12-01 Write Ben +home\n  Find the number"
    tr_plan(step, "- [ ] Call Ana\n- [ ] Pay")[0].should eq "- [ ] Write Ben +home\n- [ ] Pay"
    tr_plan(%(  Replace text of task like "Call*" in [[Plan]] with "x done"), "Call Ana", "todotxt",
      fails: "\"x done\" starts as a tick or a priority does; use Set status or Set priority for those")
  end

  it "keeps braces with literal, and writes the same text once" do
    tr_plan(%(  Replace line like "two" in [[Plan]] with literal "{n}"))[0].should eq TR_PLAN.sub("two", "{n}")
    tr_plan(%(  Replace line like "two" in [[Plan]] with "two"))[0].should eq TR_PLAN
  end

  # Predicted: an empty text empties a section, and stops for a thing.
  it "takes an empty text for what is inside, and not for the thing" do
    tr_plan(%(  Replace text of heading named "Log" in [[Plan]] with ""))[0].should eq "Intro\n\n## Log\n\n\n## Next\nkeep"
    tr_plan(%(  Replace line like "two" in [[Plan]] with ""),
      fails: "there is no text to put there; write Delete to take it away")
  end

  # Predicted: a link alone names a note, and a note is no place in one.
  it "marks Replace of a note without text of" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", format: "markdown", body: TR_PLAN)
      body = %(Recipe: R\n  Replace [[Plan]] with "x")
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).size.should eq 1
    end
  end

  it "leaves an archived note alone, and is offered as one step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Plan", format: "markdown", body: TR_PLAN).id
      args = Burl::Verbs::Args.new(JSON.parse(%({"id":#{id},"n":#{id},"t":"x"})))
      Burl::Verbs.find("note.archive").not_nil!.run(notes, args)
      expect_raises(Burl::Verbs::Refused, "Plan is archived, so it is read-only") do
        Burl::Verbs.find("text.replace_note").not_nil!.run(notes, args)
      end
      offers = Burl::Recipe::Complete.steps("Replace", Burl::Recipe::Vocabulary.of(notes))
      offers.map(&.signature.pattern).select(&.starts_with?("Replace")).should eq ["Replace {p: text} with {t: text}"]
    end
  end
end

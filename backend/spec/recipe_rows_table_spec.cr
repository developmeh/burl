require "./spec_helper"

# Plan 430, RL9a (slice 2478; Paul, 2026-12-21, REVIEW 2792 Q1-Q6), in a
# real notebook: a step names a table by the heading above it, read or
# added to, pinned on save to the heading's line id, and marked when the
# name finds no table, two, or a heading with none under it. Each example
# says what was predicted.

private RT_LOG = "## This week\n| Task | Date |\n|---|---|\n| Call the plumber @calls | 2026-12-09 |\n\n" \
                 "## Filed calls\n| Task | Date |\n|---|---|\n| Call the bank @calls | 2026-12-08 |\n\n" \
                 "## Empty\nNothing yet."

private def rt_run(notes : Burl::Notes, recipe : Burl::Note) : Burl::Recipe::Run
  body = notes.find(recipe.id).not_nil!.body
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 21))
end

private def rt_marks(notes : Burl::Notes, recipe : Burl::Note) : Array(String)
  body = notes.find(recipe.id).not_nil!.body
  Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).map(&.message)
end

private def rt_notes(db) : {Burl::Notes, Burl::Note}
  notes = Burl::Notes.new(db.db)
  log = notes.create(nil, "Calls log", format: "markdown", body: RT_LOG)
  notes.create(nil, "Inbox", format: "todotxt", body: "Call the school @calls")
  {notes, log}
end

describe "Find table named, in a notebook (plan 430, RL9a)" do
  # Predicted (AC 1): the second of the note's two tables is read by its
  # heading's name, ignoring case (Q4), and Rows of with no clause still
  # reads the first.
  it "reads the named table, and Rows of the first" do
    with_test_db do |db|
      notes, _ = rt_notes(db)
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "filed CALLS" in [[Calls log]] as filed\n  Rows of [[Calls log]] as first))
      rt_marks(notes, recipe).should be_empty
      run = rt_run(notes, recipe)
      run.run!
      run.status.done?.should be_true
      run.bindings["filed"].as(BurlRecipe::Rows).item_labels.should eq ["Call the bank @calls"]
      run.bindings["first"].as(BurlRecipe::Rows).item_labels.should eq ["Call the plumber @calls"]
    end
  end

  # Predicted (AC 4): Destructure names the Filed row's two columns.
  it "destructures a row of the named table" do
    with_test_db do |db|
      notes, _ = rt_notes(db)
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "Filed calls" in [[Calls log]] as filed\n) +
              %(  Decompose filed as first and others\n  Destructure first as task and date))
      run = rt_run(notes, recipe)
      run.run!
      run.status.done?.should be_true
      run.bindings["task"].should eq "Call the bank @calls"
      run.bindings["date"].should eq "2026-12-08"
    end
  end

  # Predicted (Q2): a heading with no table under it marks the step with
  # the heading's sentence, so the recipe runs nothing (item 8: any mark
  # stops a run). A table taken away after the run was planned fails the
  # step with the same sentence.
  it "marks and fails a step naming a heading with no table" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "Empty" in [[Calls log]] as e))
      rt_marks(notes, recipe).should eq ["Empty has no table under it."]
      body = notes.find(recipe.id).not_nil!.body
      Burl::Recipe::Run.plan(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).should eq "1 problem"
      notes.set_body(recipe.id, %(Recipe: Calls this week\n  Find table named "Filed calls" in [[Calls log]] as f))
      run = rt_run(notes, recipe)
      notes.set_body(log.id, "## Filed calls\nNone now.")
      run.run!
      run.status.failed?.should be_true
      run.records[0].reason.should eq "Filed calls has no table under it."
    end
  end

  # Predicted (AC 5, Q1): a name no heading has marks the step with AC 5's
  # sentence, naming the recipe, the table and the note.
  it "marks a step whose table is gone with AC 5's sentence" do
    with_test_db do |db|
      notes, _ = rt_notes(db)
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "Filed" in [[Calls log]] as f))
      rt_marks(notes, recipe).should eq ["Calls this week reads the table Filed in Calls log, which is gone."]
    end
  end

  # Predicted (AC 2): two headings with the name mark the step.
  it "marks a step whose name two tables carry" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      notes.set_body(log.id, RT_LOG + "\n\n## filed calls\n| Task | Date |\n|---|---|\n| x | y |")
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "Filed calls" in [[Calls log]] as f))
      rt_marks(notes, recipe).should eq [%(Two tables in Calls log are named "Filed calls". Rename one.)]
    end
  end

  # Predicted (REVIEW 2867 Q6): only headings over a table count, so a
  # second one with the name and no table marks nothing; and of a heading
  # and a lower one with the same words over the same table, the lower is
  # pinned, with no mark.
  it "counts only headings over a table, and one table once" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      body = %(Recipe: R\n  Find table named "Filed calls" in [[Calls log]] as f)
      recipe = notes.create(nil, "R", format: "recipe", body: body)
      notes.set_body(log.id, "## Filed calls\nNone yet.\n\n" + RT_LOG)
      rt_marks(notes, recipe).should be_empty
      run = rt_run(notes, recipe)
      run.run!
      run.bindings["f"].as(BurlRecipe::Rows).item_labels.should eq ["Call the bank @calls"]
      notes.set_body(log.id, "# Filed calls\n\n## Filed calls\n| Task | Date |\n|---|---|\n| x | y |")
      rt_marks(notes, recipe).should be_empty
      lower = notes.blocks.of(log.id).find!(&.text.== "## Filed calls").stable_id
      Burl::Recipe::TableRefs.bind(notes, body).not_nil!.should contain "Filed calls::#{lower}"
    end
  end

  # Predicted (Q6): Add a row and Add rows write to the named table, its
  # first table untouched, and one undo takes the rows back.
  it "adds rows to the named table" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      recipe = notes.create(nil, "File calls", format: "recipe",
        body: %(Recipe: File calls\n  Tasks of [[Inbox]] as t\n  Add rows to table named "Filed calls" in [[Calls log]] from t))
      rt_marks(notes, recipe).should be_empty
      run = rt_run(notes, recipe)
      run.run!
      run.status.done?.should be_true
      tables = BurlMd.tables(notes.find(log.id).not_nil!.body)
      tables[0].rows.map(&.cell(0)).should eq ["Call the plumber @calls"]
      tables[1].rows.map(&.cell(0)).should eq ["Call the bank @calls", "Call the school @calls"]
      tables[1].rows[1].cell(1).should eq "2026-12-21"
      run.undo!
      BurlMd.tables(notes.find(log.id).not_nil!.body)[1].rows.size.should eq 1
    end
  end
end

describe "Burl::Recipe::TableRefs.bind, a recipe's table names pinned (plan 430, RL9a)" do
  # Predicted: the step's quote gains the heading's line id, as a link
  # gains its note's; the run then finds the table by that id after the
  # heading's text changes (rewriting the step to match is RL9b's). Bound
  # again, the text is unchanged.
  it "pins the name to the heading's line id, and the run finds the table by it" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      body = %(Recipe: Calls this week\n  Find table named "Filed calls" in [[Calls log]] as filed)
      bound = Burl::Recipe::TableRefs.bind(notes, body).not_nil!
      heading = notes.blocks.of(log.id).find!(&.text.== "## Filed calls")
      bound.should eq %(Recipe: Calls this week\n  Find table named "Filed calls::#{heading.stable_id}" in [[Calls log]] as filed)
      Burl::Recipe::TableRefs.bind(notes, bound).should be_nil
      recipe = notes.create(nil, "Calls this week", format: "recipe", body: bound)
      notes.set_body_lines(log.id, notes.blocks.of(log.id).map { |b| {b.stable_id.as(String?), b.text == "## Filed calls" ? "## Archive" : b.text} })
      run = rt_run(notes, recipe)
      run.run!
      run.bindings["filed"].as(BurlRecipe::Rows).item_labels.should eq ["Call the bank @calls"]
    end
  end

  # Predicted: a name no heading carries, or two carry, is left as written.
  it "leaves a name unbound when it finds no table or two" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      Burl::Recipe::TableRefs.bind(notes, %(Recipe: R\n  Find table named "Missing" in [[Calls log]] as m)).should be_nil
      notes.set_body(log.id, RT_LOG + "\n\n## filed calls\n| Task | Date |\n|---|---|\n| x | y |")
      Burl::Recipe::TableRefs.bind(notes, %(Recipe: R\n  Find table named "Filed calls" in [[Calls log]] as f)).should be_nil
    end
  end

  # Predicted: a name retyped in front of its id, so that the quote is not
  # the saved one, is bound again by what was typed: to the heading it now
  # names, or left with no id when it names none. Before, the old id stayed
  # and the step read the old table under the new name.
  it "binds a retyped name again, and drops the old id when it names nothing" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      filed = notes.blocks.of(log.id).find!(&.text.== "## Filed calls").stable_id
      empty = notes.blocks.of(log.id).find!(&.text.== "## Empty").stable_id
      step = ->(quote : String) { %(Recipe: R\n  Find table named "#{quote}" in [[Calls log]] as f) }
      saved = step.call("Filed calls::#{filed}")
      Burl::Recipe::TableRefs.bind(notes, step.call("empty::#{filed}"), saved: saved).should eq step.call("empty::#{empty}")
      Burl::Recipe::TableRefs.bind(notes, step.call("Filed ca::#{filed}"), saved: saved).should eq step.call("Filed ca")
      Burl::Recipe::TableRefs.bind(notes, step.call("filed CALLS::#{filed}"), saved: saved).should be_nil # the same name (Q4)
    end
  end

  # Predicted: a quote as it was saved is no retyping, though its heading
  # has another name since (RL9b rewrites it), and with no saved text a
  # pinned name stays. An id no heading has stays too while its name finds
  # nothing, so a heading made again under the name can take it (AC 2).
  it "leaves a pinned name nobody retyped" do
    with_test_db do |db|
      notes, log = rt_notes(db)
      filed = notes.blocks.of(log.id).find!(&.text.== "## Filed calls").stable_id
      old = %(Recipe: R\n  Find table named "Old name::#{filed}" in [[Calls log]] as f)
      Burl::Recipe::TableRefs.bind(notes, old, saved: old).should be_nil
      Burl::Recipe::TableRefs.bind(notes, old).should be_nil
      gone = %(Recipe: R\n  Find table named "Old name::#{"0" * 32}" in [[Calls log]] as f)
      Burl::Recipe::TableRefs.bind(notes, gone, saved: "Recipe: R").should be_nil
    end
  end
end

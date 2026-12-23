require "./spec_helper"

# Epic RECIPES 2, slice 3 (note 2892): a step that names a heading, a table or
# a code block of a note in full remembers what it found, by line id, and
# follows it when its heading is renamed. Each example says what was predicted.

private PR_PLAN = <<-MD
  # 2026

  ## Costs

  | A |
  |---|
  | 1 |

  ## Setup

  ```sh
  run
  ```

  # 2027

  ## Old

  | B |
  |---|
  | 2 |
  MD

private def pr_setup(db, body : String = PR_PLAN) : {Burl::Notes, Burl::Note}
  notes = Burl::Notes.new(db.db)
  {notes, notes.create(nil, "Plan", body, format: "markdown")}
end

# The id of the first line of `note` that reads `text`.
private def pr_id(notes : Burl::Notes, note : Burl::Note, text : String) : String
  notes.blocks.of(note.id).find!(&.text.== text).stable_id
end

# `place` as a saved recipe has it, or nil when the save writes no id.
private def pr_bound(notes : Burl::Notes, place : String, saved : String? = nil) : String?
  body = "Recipe: R\n  Find #{place} in [[Plan]] as got"
  before = saved.try { |quote| "Recipe: R\n  Find #{quote} in [[Plan]] as got" }
  bound = Burl::Recipe::PlaceRefs.bind(notes, body, saved: before) || return nil
  bound.lines[1].lchop("  Find ").rchop(" in [[Plan]] as got")
end

# A recipe that finds `place`, saved with its ids.
private def pr_recipe(notes : Burl::Notes, place : String) : Burl::Note
  notes.create(nil, "R", "Recipe: R\n  Find #{pr_bound(notes, place) || place} in [[Plan]] as got", format: "recipe")
end

# What the recipe looks for now, without the ids.
private def pr_place(notes : Burl::Notes, recipe : Burl::Note) : String
  notes.find(recipe.id).not_nil!.body.lines[1].lchop("  Find ").gsub(/(?:::[0-9a-f]{32})+/, "").rchop(" in [[Plan]] as got")
end

# Each of `lines` in place of the line that reads as its key, its id kept, as
# the editor saves a line somebody typed in.
private def pr_retype(notes : Burl::Notes, note : Burl::Note, lines : Hash(String, String)) : Nil
  notes.set_body_lines(note.id, notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), lines[b.text]? || b.text} })
end

describe "a step that remembers what it found" do
  # Predicted: things first, the headings' ids last, one for each name. A
  # heading is remembered by itself, and so is one whose tasks are looked for,
  # though it has none.
  it "gets the ids of what it finds when the recipe is saved" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      costs, table, setup, code, year = ["## Costs", "| A |", "## Setup", "```sh", "# 2026"].map { |text| pr_id(notes, plan, text) }
      pr_bound(notes, %(heading named "costs")).should eq %(heading named "costs::#{costs}")
      pr_bound(notes, %("h2[Costs]")).should eq %("h2[Costs]::#{costs}")
      pr_bound(notes, %("h1[2026] h2[Costs] > table")).should eq %("h1[2026] h2[Costs] > table::#{table}::#{year}::#{costs}")
      pr_bound(notes, %(code named "Setup")).should eq %(code named "Setup::#{code}::#{setup}")
      pr_bound(notes, %("h2[Costs] task")).should eq %("h2[Costs] task::#{costs}")
    end
  end

  # Predicted: nothing is written for a step that looks afresh each time, for
  # one that finds nothing, and for a word only a run can fill.
  it "gets none for a pattern, a type alone, a word in braces or nothing found" do
    with_test_db do |db|
      notes, _ = pr_setup(db)
      [%("h2[Co*]"), %("table"), %(heading like "Costs"), %(heading), %("h2[{today}] table"), %(heading named "{today}"),
       %("h2[Gone] table"), %(heading named "Gone"), %("h2[Gone] task")].each do |place|
        pr_bound(notes, place).should be_nil
      end
    end
  end

  # Predicted: two headings of one name, each over a table, are not told
  # apart, so nothing is remembered; with one table there is no doubt.
  it "gets none when two headings have the name, unless only one has what is looked for" do
    with_test_db do |db|
      notes, plan = pr_setup(db, "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Costs\n\n| B |\n|---|\n| 2 |")
      pr_bound(notes, %("h2[Costs] table")).should be_nil
      pr_bound(notes, %(heading named "Costs")).should be_nil
      notes.set_body(plan.id, "## Costs\n\nText\n\n## Costs\n\n| B |\n|---|\n| 2 |")
      over = notes.blocks.of(plan.id).reverse_each.find!(&.text.== "## Costs").stable_id
      pr_bound(notes, %("h2[Costs] table")).should eq %("h2[Costs] table::#{pr_id(notes, plan, "| B |")}::#{over}")
    end
  end

  # Predicted: as saved it stays; with other words in front of its ids it is
  # looked for again, and loses them when it finds nothing.
  it "is looked for again when a person changes its words" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      costs, setup = pr_id(notes, plan, "## Costs"), pr_id(notes, plan, "## Setup")
      was = %("h2[Costs]::#{costs}")
      pr_bound(notes, was, saved: was).should be_nil
      pr_bound(notes, %("h2[Setup]::#{costs}"), saved: was).should eq %("h2[Setup]::#{setup}")
      pr_bound(notes, %("h2[Gone]::#{costs}"), saved: was).should eq %("h2[Gone]")
    end
  end
end

describe "a step that follows its heading" do
  # Predicted: each form has the new name after the note's save. The recipe is
  # no edit of the person's, so its time stays.
  it "is written again when the heading is renamed" do
    renamed = {
      %("h2[Costs] > table")    => %("h2[Spend] > table"),
      %(heading named "Costs")  => %(heading named "Spend"),
      %("h1[2026] h2[Costs]")   => %("h1[2026] h2[Spend]"),
      %("h2[Costs] task")       => %("h2[Spend] task"),
      %("h2[Setup] > code[sh]") => %("h2[Setup] > code[sh]"),
    }
    renamed.each do |place, after|
      with_test_db do |db|
        notes, plan = pr_setup(db)
        recipe = pr_recipe(notes, place)
        pr_retype(notes, plan, {"## Costs" => "## Spend"})
        pr_place(notes, recipe).should eq after
        notes.find(recipe.id).not_nil!.updated_at.should eq recipe.updated_at
      end
    end
  end

  # Predicted: Old takes the name Costs, which another heading has. Each step
  # gets the year above its heading, and finds its own table alone.
  it "gets the heading above when the new name is not enough" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      old, costs = pr_recipe(notes, %("h2[Old] > table")), pr_recipe(notes, %("h2[Costs] > table"))
      pr_retype(notes, plan, {"## Old" => "## Costs"})
      pr_place(notes, old).should eq %("h1[2027] > h2[Costs] > table")
      pr_place(notes, costs).should eq %("h1[2026] > h2[Costs] > table")
      notes.find(old.id).not_nil!.body.should contain "::#{pr_id(notes, plan, "| B |")}::#{pr_id(notes, plan, "# 2027")}::"
    end
  end

  # Predicted: the words stay, and the new table's id goes in after the first.
  it "remembers a table added under its heading" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      recipe = pr_recipe(notes, %("h2[Costs] table"))
      lines = notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      at = lines.index!(&.[1].== "| 1 |") + 1
      ["", "| C |", "|---|", "| 3 |"].reverse_each { |text| lines.insert(at, {nil, text}) }
      notes.set_body_lines(plan.id, lines)
      ids = ["| A |", "| C |", "## Costs"].map { |text| pr_id(notes, plan, text) }
      notes.find(recipe.id).not_nil!.body.should contain %("h2[Costs] table::#{ids.join("::")}")
    end
  end

  # Predicted: not a byte changes, since no words here find the same thing: a
  # table moved away, a name a query cannot hold, a heading that is gone.
  it "is left as it is when no words find what it found" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      recipe = pr_recipe(notes, %("h2[Costs] table"))
      body = notes.find(recipe.id).not_nil!.body
      lines = notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      table = lines[4, 3]
      notes.set_body_lines(plan.id, lines[0, 4] + lines[7..] + [{nil.as(String?), ""}] + table)
      notes.find(recipe.id).not_nil!.body.should eq body
      notes.set_body_lines(plan.id, lines.map { |(id, text)| {id, text == "## Costs" ? "## All *" : text} })
      notes.find(recipe.id).not_nil!.body.should eq body
      notes.set_body_lines(plan.id, lines.reject(&.[1].== "## Costs"))
      notes.find(recipe.id).not_nil!.body.should eq body
    end
  end

  # Predicted: a step with ids is looked at after a save of its note, whatever
  # its words are, and one with a bound link alone is not.
  it "is looked for after a save of the note it links, and no other recipe is" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      notes.create(nil, "Links", "Recipe: Links\n  Find heading in [[Plan::#{plan.stable_id}]] as got", format: "recipe")
      before = notes.table_resync_queries
      pr_retype(notes, plan, {"## Setup" => "## Start"})
      notes.table_resync_queries.should eq before
      pr_recipe(notes, %("h2[Costs]"))
      pr_retype(notes, plan, {"## Start" => "## Setup"})
      notes.table_resync_queries.should eq before + 1
    end
  end
end

# Two headings with one name (burl-coordinator, 2026-12-22): both are a right
# answer to a step that reads, and a step that writes never picks one.
private PR_TWO = "## Costs\n\n- [ ] Rent\n\n## Costs\n\n- [ ] Food"

private def pr_run(notes : Burl::Notes, recipe : Burl::Note) : Burl::Recipe::Run
  body = notes.find(recipe.id).not_nil!.body
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 22))
  run.run!
  run
end

describe "a step whose heading's name another heading has" do
  # Predicted: it finds both and is not marked. The cost: once one of the two
  # is renamed, it goes on with the other, its words as they were.
  it "finds both when it reads, and the one that is left after a rename" do
    with_test_db do |db|
      notes, plan = pr_setup(db, PR_TWO)
      recipe = pr_recipe(notes, %("h2[Costs] task"))
      body = notes.find(recipe.id).not_nil!.body
      body.should_not contain "::"
      Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).reject(&.info).should be_empty
      pr_run(notes, recipe).bindings["got"].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Rent", "Food"]
      lines = notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(plan.id, [{lines[0][0], "## Spend"}] + lines[1..])
      notes.find(recipe.id).not_nil!.body.should eq body
      pr_run(notes, recipe).bindings["got"].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Food"]
    end
  end

  # Predicted: a step that writes stops, says how many there are, and leaves
  # the note alone (SPEC 2, *A place MUST be one thing*).
  it "stops a step that writes there" do
    with_test_db do |db|
      notes, plan = pr_setup(db, PR_TWO)
      recipe = notes.create(nil, "W", %(Recipe: W\n  Add text "New" to heading named "Costs" in [[Plan]]), format: "recipe")
      run = pr_run(notes, recipe)
      run.status.failed?.should be_true
      run.records[0].reason.should eq %(there are 2 of heading named "Costs" in Plan; say which one)
      notes.find(plan.id).not_nil!.body.should eq PR_TWO
    end
  end
end

# The marks of the recipe as it is saved, the gray notes left out.
private def pr_marks(notes : Burl::Notes, recipe : Burl::Note) : Array(Burl::Recipe::Issue)
  Burl::Recipe.lint(notes.find(recipe.id).not_nil!.body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id)
end

describe "a step that no longer finds what it remembers" do
  # Predicted: the sentence names the heading the table is under now, or says
  # that it is gone; the recipe does not run; and the fix takes the ids out and
  # changes no word.
  it "is marked, and stops the run" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      recipe = pr_recipe(notes, %("h2[Costs] table"))
      pr_marks(notes, recipe).should be_empty
      lines = notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(plan.id, lines[0, 4] + lines[7..] + [{nil.as(String?), ""}] + lines[4, 3])
      mark = pr_marks(notes, recipe)[0]
      mark.message.should eq "The table under Costs has moved to Old, and this step no longer finds it."
      mark.fix.not_nil!.lines.should eq [%(  Find "h2[Costs] table" in [[Plan]] as got)]
      Burl::Recipe::Run.plan(notes.find(recipe.id).not_nil!.body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).should eq "1 problem"
      notes.set_body_lines(plan.id, lines[0, 4] + lines[7..])
      pr_marks(notes, recipe).map(&.message).should eq ["A table this step found under Costs is gone."]
    end
  end

  # Predicted: a second heading with the name does not hide the first from a
  # step that reads, so there is no mark; a heading taken out is one.
  it "is not marked for a second heading of the name, and is for a heading that is gone" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      recipe = pr_recipe(notes, %("h2[Costs] task"))
      lines = notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(plan.id, lines + [{nil.as(String?), "## Costs"}])
      pr_marks(notes, recipe).should be_empty
      notes.set_body_lines(plan.id, lines.reject(&.[1].== "## Costs"))
      pr_marks(notes, recipe).map(&.message).should eq ["The heading Costs this step found is gone."]
    end
  end
end

describe "a verb whose step no longer finds what it remembers" do
  # Predicted: Costs is renamed to a name a query cannot hold, and another
  # heading takes its old name. By its words the verb would now write there. So
  # the recipe that calls it, two calls up, is marked and does not run, and
  # neither heading is written to.
  it "stops the recipe that calls it before it writes anywhere else" do
    with_test_db do |db|
      notes, plan = pr_setup(db)
      add = %(Verb: Note it\n  Doc: Adds a line.\n  Add text "New" to "h2[Costs]" in [[Plan]])
      notes.create(nil, "Note it", Burl::Recipe::PlaceRefs.bind(notes, add).not_nil!, format: "recipe")
      notes.create(nil, "Do it", "Verb: Do it\n  Doc: Calls the other.\n  Note it", format: "recipe")
      recipe = notes.create(nil, "R", "Recipe: R\n  Do it", format: "recipe")
      pr_marks(notes, recipe).should be_empty
      pr_retype(notes, plan, {"## Costs" => "## All *", "## Old" => "## Costs"})
      body = notes.find(plan.id).not_nil!.body
      mark = pr_marks(notes, recipe)
      mark.map { |issue| {issue.line, issue.message} }.should eq [{2, "Do it has 1 problem, so this step cannot run."}]
      Burl::Recipe::Run.plan("Recipe: R\n  Do it", "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).should eq "1 problem"
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      notes.create(nil, "Chores", "[[R]] due:2099-01-05 rec:1d", format: "todotxt")
      acceptance.accept!(recipe.id)
      Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, Burl::Recipe::Schedule::TableRunLog.new(db.db), Time.utc(2099, 1, 5, 7, 0), "device-a")
        .map { |done| {done.outcome, done.reason} }.should eq [{"failed", "1 problem"}]
      notes.find(plan.id).not_nil!.body.should eq body
    end
  end
end

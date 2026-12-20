require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, RL4 (SLICE 2096, REVIEW 2153): a template step given rows
# makes one note per row, in one write. Each example's comment says what
# was predicted before it first ran.

private ROWS_DAY = Time.utc(2026, 8, 23)

private def rows_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, ROWS_DAY)
end

private PEOPLE_RECIPE = <<-RECIPE
  Recipe: Add the team
    Doc: A note under People for each new person.
    Make note "{name}" under [[People]] from template [[Person]] with:
      | name | due        |
      | Ana  | 2026-12-01 |
      | Ben  | {today}    |
  RECIPE

private def people(notes : Burl::Notes) : {Int64, Int64}
  folder = notes.create(nil, "People")
  person = notes.create(nil, "Person", body: "# {title}\n\nDue: {due}\n\n## Notes", format: "markdown")
  {folder.id, person.id}
end

describe "a template step given rows (RL4)" do
  # Predicted (AC 1, 2): ADR-0064's People example makes Ana and Ben under
  # People in one step; Ben's {today} is the run's day, filled into the
  # template's {due}.
  it "makes a note per row, each row's fields filled into the template" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, _ = people(notes)
      run = rows_run(notes, PEOPLE_RECIPE)
      run.step!.should be_true
      run.status.done?.should be_true
      made = notes.children(folder).map { |n| {n.title, n.body} }
      made.should eq([{"Ana", "# Ana\n\nDue: 2026-12-01\n\n## Notes"},
                      {"Ben", "# Ben\n\nDue: 2026-08-23\n\n## Notes"}])
      # A list call since RL8 unit 4b1: burl's own Make note, a pass per row.
      run.records[0].node.as(BurlRecipe::Run::Plan::Unrolled).passes.map(&.label).should eq(["Ana", "Ben"])
    end
  end

  # Predicted (AC 1): one undo removes both notes.
  it "takes both notes back in one undo" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, _ = people(notes)
      run = rows_run(notes, PEOPLE_RECIPE)
      run.run!
      notes.children(folder).size.should eq(2)
      run.undo!
      notes.children(folder).should be_empty
    end
  end

  # Predicted (AC 2): a JSON object on the line makes one note.
  it "makes one note from a JSON object on the step's line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, _ = people(notes)
      run = rows_run(notes, %(Recipe: r\n  Make note "{name}" under [[People]] from template [[Person]] with {"name": "Ana", "due": "{tomorrow}"}))
      run.run!
      notes.children(folder).map { |n| {n.title, n.body} }
        .should eq([{"Ana", "# Ana\n\nDue: 2026-08-24\n\n## Notes"}])
    end
  end

  # Predicted (AC 4; REVIEW 2153 item 3): row 2 has no name, so its note
  # has no title; the step fails at row 2 and neither note exists.
  it "leaves no note when the second row fails, and stops at that step" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, _ = people(notes)
      body = PEOPLE_RECIPE.sub("| Ben  | {today}    |", "|      | {today}    |") + %(\n  Make note "After" under [[People]] from template [[Person]])
      run = rows_run(notes, body)
      run.run!
      notes.children(folder).should be_empty
      run.status.failed?.should be_true
      run.records[0].leaves.find(&.outcome.failed?).not_nil!.reason.should eq("a new note needs a title; nothing was made")
      run.records[0].leaves.count(&.outcome.not_kept?).should eq(1)
      run.records[1].outcome.pending?.should be_true
      run.wrote?.should be_false
    end
  end

  # Predicted (AC 3): a short row and broken JSON are each marked with
  # their line and reason, and nothing plans.
  it "marks a short row and JSON that does not parse" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      people(notes)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      short = PEOPLE_RECIPE.sub("| Ben  | {today}    |", "| Ben  |")
      Burl::Recipe.lint(short, "recipe", vocabulary, nil).map { |i| {i.line, i.message} }
        .should eq([{6, "Give this row 2 cells, one for each field the first row names; it has 1"}])
      broken = %(Recipe: r\n  Make note "{name}" under [[People]] from template [[Person]] with {"name": "Ana",)
      Burl::Recipe.lint(broken, "recipe", vocabulary, nil).map { |i| {i.line, i.message} }
        .should eq([{2, "Fix this JSON value: check its brackets, quotes and commas"}])
    end
  end

  # Predicted (REVIEW 2153 item 2): preview lists each row's notes under
  # it, writing nothing, and its "Not predicted" once.
  it "previews each row's note under the row, writing nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, _ = people(notes)
      sight = rows_run(notes, PEOPLE_RECIPE).preview[0]
      sight.passes.map { |p| {p.label, p.before.flat_map(&.changes).map(&.before)} }.should eq([{"Ana", ["Ana"]}, {"Ben", ["Ben"]}])
      sight.unpredicted.size.should eq(1)
      notes.children(folder).should be_empty
    end
  end
end

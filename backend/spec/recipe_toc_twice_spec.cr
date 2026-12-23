require "./spec_helper"

# Epic RECIPES 2, slice 3: Paul's table of contents recipe (note 2871, the
# text he ran on 2026-12-22) deletes its section and makes it again on each
# run, on a schedule. It has to stay quiet: it runs each time, with no mark
# and no ask to accept it again.

private TOC_RECIPE = <<-RECIPE
  Recipe: Table of contents, proposed
      Schedule: cron "* * * * *"
      Notes of [[Trial]] as notes
      Rows from notes taking .link and .title as rows
      Find heading named "ToC" in [[Trial]] as old
      Delete old
      Add table "ToC"  to [[Trial]] with columns "title" and "link"
      Find table named "ToC" in [[Trial]]
      Add rows to table named "ToC" in [[Trial]] from rows
  RECIPE

# The recipe as the editor saves it: each name that finds something now keeps
# its line id.
private def toc_save(notes : Burl::Notes, recipe : Burl::Note) : Nil
  body = notes.find(recipe.id).not_nil!.body
  body = Burl::Recipe::TableRefs.bind(notes, body) || body
  body = Burl::Recipe::PlaceRefs.bind(notes, body) || body
  notes.set_body(recipe.id, body)
end

# Three scheduled runs, a note added under Trial before each, and after each
# one: how it ended, why, what is marked, and whether it is still accepted.
# With `before`, the recipe was run once by hand and saved again first, so
# Trial has the section and the steps can hold its ids.
private def toc_runs(before : Bool) : Array({String, String?, Array(String), Bool})
  runs = [] of {String, String?, Array(String), Bool}
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    trial = notes.create(nil, "Trial", "# Trial\n\nText", format: "markdown")
    recipe = notes.create(nil, "Contents", TOC_RECIPE, format: "recipe")
    if before
      notes.create(trial.id, "First", "")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = Burl::Recipe::Run.plan(TOC_RECIPE, "recipe", vocabulary, recipe.id)
      raise "did not plan: #{plan}" if plan.is_a?(String)
      Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2099, 1, 5), pressed: true).run!
    end
    toc_save(notes, recipe)
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
    acceptance.accept!(recipe.id).should be_true
    log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
    3.times do |k|
      notes.create(trial.id, "Page #{k}", "")
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, k))
      body = notes.find(recipe.id).not_nil!.body
      marks = Burl::Recipe.marks(body, "recipe", Burl::Recipe::Vocabulary.of(notes), recipe.id).reject(&.info).map(&.message)
      outcome = done.first?.try(&.outcome) || "did not run"
      runs << {outcome, done.first?.try(&.reason), marks, acceptance.accepted?(recipe.id)}
      STDERR.puts "toc before=#{before} run #{k + 1}: #{runs.last}\n#{body}\n--- Trial\n#{notes.find(trial.id).not_nil!.body}\n---"
    end
  end
  runs
end

describe "Paul's table of contents recipe, run on its schedule" do
  quiet = Array.new(3) { {"ran", nil.as(String?), [] of String, true} }

  # Predicted: saved while Trial has no section, its steps hold no id, so
  # nothing follows anything and every run is quiet.
  it "stays quiet when it was saved before the section was there" do
    toc_runs(before: false).should eq quiet
  end

  # Predicted from the code, and this is the fault: the steps hold the ids of
  # the heading the run deletes. The table's name is pinned to the new one and
  # the accept is not carried; the heading's place is marked as gone. So the
  # first run is the only one.
  it "stays quiet when it was saved with the section there" do
    toc_runs(before: true).should eq quiet
  end
end

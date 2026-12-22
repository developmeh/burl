require "./spec_helper"

# Epic RECIPES 2: the five recipes a person is given to try the new steps
# with, run in order in one notebook. The example says what was predicted.

private TRY_START = <<-RECIPE
  Recipe: Trial 1 start
    Make markdown note "Trial log" under [[Trial]] as log
    Add text to log:
      """
      ## Status
      Not counted yet.

      ## Notes
      Draft: one
      Keep this line
      Draft: two
      """
    Make todo.txt note "Trial calls" under [[Trial]] as calls
    Add text to calls:
      """
      Call the bank +home
      Call Ana +work
      Buy stamps +home
      """
  RECIPE

private TRY_FILE = <<-RECIPE
  Recipe: Trial 2 file the calls
    Tasks of [[Trial calls]] with status "open" as open
    Add table "Filed calls" to [[Trial log]] with columns "Task" and "Date"
    Add rows to table named "Filed calls" in [[Trial log]] from open
  RECIPE

private TRY_TIDY = <<-RECIPE
  Recipe: Trial 3 tidy the log
    Tasks of [[Trial calls]] with status "open" as open
    Count open as n
    Replace text of heading named "Status" in [[Trial log]] with "{n} calls are open on {today}."
    Find line like "Draft: *" in [[Trial log]] as drafts
    Delete drafts
  RECIPE

private TRY_NEXT = <<-RECIPE
  Recipe: Trial 4 the next call
    Find task matching "+home" in [[Trial calls]] as next and _
    Set due of next to "{today}"
    Add text "- {next.words}" to heading named "Notes" in [[Trial log]]
  RECIPE

private TRY_CONTENTS = <<-RECIPE
  Recipe: Trial 5 contents
    Notes of [[Trial]] as pages
    Rows from pages taking .link and count "h2" as found
    Add table "Contents" to [[Trial]] with columns "Note" and "Headings"
    Replace rows of table named "Contents" in [[Trial]] with found
  RECIPE

private def try_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, body.lines[0].lchop("Recipe: "), body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  run = Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22))
  run.run!
  run.records.compact_map(&.reason).should be_empty
  run
end

describe "The recipes to try" do
  # Predicted: each leaves what its text says, a second run of 2 and of 5
  # adds nothing, and an undo of 3 brings the drafts back.
  it "run in order, and leave what they say" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trial = notes.create(nil, "Trial", format: "markdown").id
      body = ->(title : String) { notes.all.find! { |note| note.title == title }.body }

      try_run(notes, TRY_START)
      log = body.call("Trial log")
      log.should eq "## Status\nNot counted yet.\n\n## Notes\nDraft: one\nKeep this line\nDraft: two"
      body.call("Trial calls").should eq "Call the bank +home\nCall Ana +work\nBuy stamps +home"

      try_run(notes, TRY_FILE)
      filed = body.call("Trial log")
      filed.should contain "Filed calls"
      filed.scan("2026-12-22").size.should eq 3
      try_run(notes, TRY_FILE)
      body.call("Trial log").should eq filed

      tidy = try_run(notes, TRY_TIDY)
      body.call("Trial log").should contain "## Status\n3 calls are open on 2026-12-22."
      body.call("Trial log").should_not contain "Draft"
      tidy.undo!
      body.call("Trial log").should eq filed

      try_run(notes, TRY_NEXT)
      body.call("Trial calls").should eq "Call the bank +home due:2026-12-22\nCall Ana +work\nBuy stamps +home"
      body.call("Trial log").should contain "- Call the bank"

      try_run(notes, TRY_CONTENTS)
      contents = body.call("Trial")
      contents.should contain "[[Trial log"
      contents.should contain "[[Trial calls"
      try_run(notes, TRY_CONTENTS)
      body.call("Trial").should eq contents
      notes.find(trial).not_nil!.title.should eq "Trial"
    end
  end
end

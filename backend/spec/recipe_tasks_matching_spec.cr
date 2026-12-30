require "./spec_helper"

# Plan 430, RL8 unit 6 (REVIEW 2774 Q1): `Tasks of ... matching "<query>"`
# in a real notebook, its query read in task search's language, a token at
# a time as a saved view's are (`SmartView.term_of`): `+project`,
# `@context`, `(A)`, `key:value`, `due_before:`/`due_after:` with a day, a
# leading `-` to leave out; the other words are text. Kinds join with and,
# the same kind with or, as search's default grouping does. `{today}` in
# the quote is the run's day. Each example says what was predicted.

private def tm_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 21))
end

private TM_INBOX = "Buy stamps +home due:2026-12-21\nCall plumber +home due:2026-12-22\n" \
                   "Read a book +fun @couch due:2026-12-21\nx 2026-12-20 Water plants +home due:2026-12-21"

# The labels `Tasks of [[Inbox]] <filters> as got` binds.
private def tm_got(filters : String) : Array(String)
  labels = [] of String
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", format: "todotxt", body: TM_INBOX)
    run = tm_run(notes, "Recipe: R\n  Tasks of [[Inbox]] #{filters} as got")
    run.run!
    failed = run.records.find(&.outcome.failed?)
    raise "failed: #{failed.reason}" if failed
    labels = run.bindings["got"].as(BurlRecipe::Tasks).item_labels
  end
  labels
end

describe "Tasks of ... matching, in a notebook (plan 430, RL8 unit 6)" do
  # Predicted: a project and a due day, both holding, the day being the
  # run's; open and done alike, as Tasks of gives both.
  it "keeps the tasks a project and the run's due day match" do
    tm_got(%(matching "+home due:{today}"))
      .should eq ["Buy stamps +home due:2026-12-21", "Water plants +home due:2026-12-21"]
  end

  # Predicted: with status, only the open one.
  it "holds with with status" do
    tm_got(%(with status "open" and matching "+home due:{today}")).should eq ["Buy stamps +home due:2026-12-21"]
  end

  # Predicted: a context, a word of text, a due bound, and a left-out tag.
  it "reads contexts, words, due bounds and a leading minus" do
    tm_got(%(matching "@couch")).should eq ["Read a book +fun @couch due:2026-12-21"]
    tm_got(%(matching "plumber")).should eq ["Call plumber +home due:2026-12-22"]
    tm_got(%(matching "due_after:2026-12-21")).should eq ["Call plumber +home due:2026-12-22"]
    tm_got(%(matching "-+home")).should eq ["Read a book +fun @couch due:2026-12-21"]
  end

  # Predicted (Paul, 2026-12-21, REVIEW 2786 Q3: "The run's day: today,
  # tomorrow and yesterday after due:, due_before: and due_after: are
  # dates"): the date words are the run's day and the days either side.
  it "reads today, tomorrow and yesterday after a due key as the run's days" do
    tm_got(%(matching "+home due:today"))
      .should eq ["Buy stamps +home due:2026-12-21", "Water plants +home due:2026-12-21"]
    tm_got(%(matching "due:tomorrow")).should eq ["Call plumber +home due:2026-12-22"]
    tm_got(%(matching "due_after:today")).should eq ["Call plumber +home due:2026-12-22"]
    tm_got(%(matching "+home due_before:tomorrow -due:yesterday"))
      .should eq ["Buy stamps +home due:2026-12-21", "Water plants +home due:2026-12-21"]
  end

  # Predicted (burl-coordinator, 2026-12-21): a due bound that is no day
  # fails the step, in the preview first, naming a day to write instead.
  it "fails a due bound that is no day" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Inbox", format: "todotxt", body: TM_INBOX)
      # Written in the recipe it would be marked; here a name holds it.
      body = %(Recipe: R\n  Declare "someday" as word\n  Tasks of [[Inbox]] matching "due_before:{word}" as got)
      text = "due_before:someday is no filter: a due bound is a day, as due_before:2026-12-21."
      tm_run(notes, body).preview[1].reason.should eq("would fail: #{text}")
      run = tm_run(notes, body)
      run.run!
      run.status.failed?.should be_true
      run.records[1].reason.should eq(text)
    end
  end
end

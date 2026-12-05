require "./spec_helper"
require "../src/burl/mcp"

# Plan 430 backlog (v): inside a verb note's frame, a binding is shown with
# the kind its slot declares. Step-through showed `day text 2026-11-28`
# for a `{day: date}` slot and `shot text Screenshot ...png` for a
# `{shot: attachment}` one, because the panel guessed from the value.
# The run now keeps each name's declared kind beside its value.
#
# Predicted before the change: this does not compile, since a run keeps
# no kinds.

private BK_DAY = Time.utc(2026, 11, 18)

private BK_VERB = "Verb: Open a page for {day: date} in {where: note} as {label: text}\n" \
                  "  Doc: Renames a note for a day.\n  day: the day\n  where: the note\n  label: a word\n" \
                  "  Rename where to \"{label} {day}\""

private def bk_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, BK_DAY)
end

describe "a binding's kind in a verb note's frame" do
  it "is the kind its slot declares, and a date word is a date" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Pages", body: BK_VERB, format: "recipe")
      page = notes.create(nil, "Page")
      run = bk_run(notes, "Recipe: r\n  Open a page for \"{tomorrow}\" in [[Page]] as \"Plan\"")
      run.step_into!.should be_true
      run.bindings["day"].should eq("2026-11-19")
      run.kinds["day"].should eq(BurlRecipe::Kind::Date)
      run.kinds["where"].should eq(BurlRecipe::Kind::Note)
      run.kinds["label"].should eq(BurlRecipe::Kind::Text)
      run.kinds["today"].should eq(BurlRecipe::Kind::Date)
      run.step!.should be_true
      inner = run.records[0].children[0]
      inner.kinds["day"].should eq(BurlRecipe::Kind::Date)
      notes.find(page.id).not_nil!.title.should eq("Plan 2026-11-19")
    end
  end

  it "keeps the recipe's own kinds once the frame closes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Pages", body: BK_VERB, format: "recipe")
      notes.create(nil, "Page")
      notes.create(nil, "Inbox")
      run = bk_run(notes, "Recipe: r\n  Open a page for \"{today}\" in [[Page]] as \"Plan\"\n  Rename [[Inbox]] to \"Done\" as box")
      run.run!
      run.status.done?.should be_true
      run.kinds.has_key?("day").should be_false
      run.kinds["box"].should eq(BurlRecipe::Kind::Note)
      run.records[1].kinds["box"].should eq(BurlRecipe::Kind::Note)
    end
  end
end

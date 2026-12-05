require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, backlog (t), which is slice 3's own AC: "Running it twice on
# one day leaves one note." The demo's *Start the day*, run twice on one
# day, made two notes titled that day under Journal.

private JOURNAL_TWICE_DAY = Time.utc(2026, 11, 27)

private def journal_twice_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, JOURNAL_TWICE_DAY)
end

private JOURNAL_TWICE_RECIPE = <<-RECIPE
  Recipe: Start the day
    Make note "{today}" under [[Journal]] from template [[Day template]] as today_note
    Move open tasks of "home" from [[Inbox]] to today_note
  RECIPE

describe "a journal recipe run twice on one day" do
  it "makes one note, says already done the second time, and binds the note it made" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      journal = notes.create(nil, "Journal")
      notes.create(nil, "Day template", body: "Plan for {today}\n", format: "todotxt")
      notes.create(nil, "Inbox", body: "water plants +home\ncall bank +work\n", format: "todotxt")

      first = journal_twice_run(notes, JOURNAL_TWICE_RECIPE)
      first.run!
      first.status.done?.should be_true
      first.records[0].outcome.written?.should be_true

      second = journal_twice_run(notes, JOURNAL_TWICE_RECIPE)
      second.run!
      second.status.done?.should be_true
      second.records[0].outcome.already_done?.should be_true

      days = notes.children(journal.id).select { |n| n.title == "2026-11-27" }
      days.size.should eq(1)
      # The second run binds the day note that is already there, not
      # Journal, so a later step writes into it.
      second.records[0].bindings["today_note"].should eq(days[0].id)
      notes.find(journal.id).not_nil!.body.should_not contain("water plants")
    end
  end

  it "still makes a second note with that title when called outside a recipe run" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      journal = notes.create(nil, "Journal")
      template = notes.create(nil, "Day template", body: "x")
      args = Burl::Verbs::Args.new(JSON.parse(%({"title":"Notes","parent":#{journal.id},"template":#{template.id}})))
      verb = Burl::Verbs::NoteFromTemplate.new
      verb.run(notes, args)
      verb.run(notes, args)
      notes.children(journal.id).count { |n| n.title == "Notes" }.should eq(2)
    end
  end
end

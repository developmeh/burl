require "./spec_helper"

# What a due run wrote is told with how it ended, so a caller can take those
# notes as seen (note 2871, TRIGGER). Every `wrote_` name is this file's own.
private WROTE_NOW = Time.utc(2099, 1, 5, 7, 1)

describe "the notes a due run wrote" do
  # Predicted: the two notes its move changed.
  it "are named with its outcome" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", "One +home", format: "todotxt").id
      today = notes.create(nil, "Today", "Walk +health", format: "todotxt").id
      recipe = notes.create(nil, "Tidy", "Recipe: Tidy\n  Schedule: every day at 07:00\n" \
                                         "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]",
        format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, WROTE_NOW)
      done.map(&.outcome).should eq(["ran"])
      done.first.wrote.sort.should eq([inbox, today].sort)
    end
  end
end

require "./spec_helper"

# Plan 430 slice 6 (ADR-0061): the due-check runs what is due and records
# it in `recipe_runs`. Each example says what was predicted.

private def sr_recipe(notes, title : String, body : String)
  notes.create(nil, title, body: body, format: "recipe")
end

describe "Burl::Recipe::Schedule.run_due" do
  # Predicted: a late run of an accepted scheduled recipe writes its step
  # (the inbox is archived), records one `ran` row for the occurrence with
  # the number of changes, and a second call finds it recorded and does
  # nothing. The unaccepted twin is never run.
  it "runs the latest due occurrence once and records it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = sr_recipe(notes, "Tidy", "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]")
      sr_recipe(notes, "Never", "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Other]]")
      inbox = notes.create(nil, "Inbox")
      notes.create(nil, "Other")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a")
      done.map { |d| {d.title, d.scheduled_for, d.outcome, d.written} }.should eq([{"Tidy", "2099-01-05T07:00", "ran", 1}])
      notes.find(inbox.id).not_nil!.archived?.should be_true
      rows = log.list(recipe.stable_id)
      rows.map { |r| {r.scheduled_for, r.device, r.outcome, r.ran_at} }.should eq([{"2099-01-05T07:00", "device-a", "ran", "2099-01-05T09:12"}])
      Burl::Recipe::Schedule.history(log, recipe.stable_id, "device-a")[0].outcome.should eq("ran late 09:12")
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 13), "device-a").should be_empty
    end
  end

  # Predicted: with `Skip if missed` a late occurrence is recorded as
  # skipped and writes nothing; an on-time one (07:01) runs.
  it "skips a late occurrence of a skip-if-missed recipe, and runs an on-time one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = sr_recipe(notes, "Tidy", "Recipe: r\n  Schedule: every day at 07:00\n  Skip if missed\n  Archive [[Inbox]]")
      inbox = notes.create(nil, "Inbox")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a")
      done.map { |d| {d.outcome, d.written} }.should eq([{"skipped", 0}])
      notes.find(inbox.id).not_nil!.archived?.should be_false
      log.list(recipe.stable_id)[0].detail.should contain("skip if missed")
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 6, 7, 1), "device-a").map(&.outcome).should eq(["ran"])
      notes.find(inbox.id).not_nil!.archived?.should be_true
    end
  end

  # Predicted: a recipe that no longer plans (its link dangles) is recorded
  # as failed with the reason, once, and not tried again.
  it "records a recipe that cannot be planned as failed, once" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = sr_recipe(notes, "Broken", "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Nowhere]]")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a")
      done.map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 0, "1 problem"}])
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 2), "device-a").should be_empty
    end
  end
end

require "./spec_helper"

# Plan 430, SLICE ACCEPTOFF (security-coordinator's read, 2026-12-21): a
# scheduled recipe in Archive or Deleted never runs. `Notes#all` holds
# both, and accepting a recipe does not end when it is put away.
#
# Predicted before the change: the accepted recipe runs from Archive and
# from Deleted, by its Schedule: line and by a todo.txt line, and the
# todo.txt line has no mark. The two controls hold already.

private def sa_setup(schedule : String = "\n  Schedule: every day at 07:00", &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    recipe = notes.create(nil, "Tidy", format: "recipe", body: %(Recipe: Tidy#{schedule}\n  Rename [[Inbox]] to "Done"))
    inbox = notes.create(nil, "Inbox")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    yield notes, recipe, inbox, acceptance, Burl::Recipe::Schedule::TableRunLog.new(db.db)
  end
end

private def sa_run(notes, acceptance, log)
  Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a")
end

describe "a scheduled recipe that was put away (plan 430, ACCEPTOFF)" do
  it "runs while it is in the tree (the control)" do
    sa_setup do |notes, _, inbox, acceptance, log|
      sa_run(notes, acceptance, log).map(&.outcome).should eq ["ran"]
      notes.find(inbox.id).not_nil!.title.should eq "Done"
    end
  end

  it "does not run from Archive, though it was accepted" do
    sa_setup do |notes, recipe, inbox, acceptance, log|
      notes.set_archived(recipe.id, true)
      acceptance.accepted?(recipe.id).should be_true
      Burl::Recipe::Schedule.pending(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1)).should be_empty
      sa_run(notes, acceptance, log).should be_empty
      notes.find(inbox.id).not_nil!.title.should eq "Inbox"
    end
  end

  it "does not run from Deleted, though it was accepted" do
    sa_setup do |notes, recipe, inbox, acceptance, log|
      Burl::Deleted.trash!(notes, recipe.id)
      notes.find(recipe.id).not_nil!.deleted?.should be_true
      sa_run(notes, acceptance, log).should be_empty
      notes.find(inbox.id).not_nil!.title.should eq "Inbox"
    end
  end

  it "does not run from a todo.txt line, which stays unticked and says why" do
    sa_setup("") do |notes, recipe, inbox, acceptance, log|
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05", format: "todotxt")
      spec_typed!(notes, acceptance, todo.id)
      Burl::Recipe::TodoLint.check(todo.body, notes, acceptance).should be_empty
      notes.set_archived(recipe.id, true)
      sa_run(notes, acceptance, log).should be_empty
      notes.find(inbox.id).not_nil!.title.should eq "Inbox"
      body = notes.find(todo.id).not_nil!.body
      body.should start_with("Run ")
      Burl::Recipe::TodoLint.check(body, notes, acceptance).map(&.message).should eq ["Tidy is archived, so this line will not run."]
    end
  end

  it "runs again once it is taken out of Archive (the control)" do
    sa_setup do |notes, recipe, _, acceptance, log|
      notes.set_archived(recipe.id, true)
      sa_run(notes, acceptance, log).should be_empty
      notes.set_archived(recipe.id, false)
      sa_run(notes, acceptance, log).map(&.outcome).should eq ["ran"]
    end
  end
end

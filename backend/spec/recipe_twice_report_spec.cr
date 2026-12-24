require "./spec_helper"

# Plan 430 backlog (h), part 2, REVIEW 2195 redrawn and answered A (Paul,
# 2026-12-05): a scheduled recipe that is not safe to run twice is told from
# the runs themselves, with no preview. A run by hand of a scheduled recipe
# is recorded beside its occurrences, under a stamp that is not a date
# ("hand:<stamp>"), so no due-check counts it. When one copy runs the recipe
# twice in a day and the second run makes a change the first had made, the
# history says the recipe is not safe to run twice.
#
# Predicted before the change: Schedule.record_by_hand does not exist.

private TR_UNSAFE = "Recipe: Tidy the inbox\n  Schedule: every weekday at 07:00\n" \
                    "  Rename [[Inbox]] to \"Inbox {today}\" as box\n  Rename box to \"Inbox\""
private TR_SAFE = "Recipe: Date the inbox\n  Schedule: every weekday at 07:00\n" \
                  "  Rename [[Inbox]] to \"Inbox {today}\""
private TR_DAY = Time.utc(2099, 1, 5, 7, 1) # a Monday

private def tr_setup(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    recipe = notes.create(nil, "Tidy", body: body, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
    yield notes, recipe, acceptance, log
  end
end

# A run by hand at `at`, as burl-ui makes one, then recorded.
private def tr_by_hand(notes, recipe, acceptance, log, at : Time, device = "device-a") : Nil
  note = notes.find(recipe.id).not_nil!
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(note.body, "recipe", vocabulary, note.id)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  run = Burl::Recipe::Run.new(notes, plan, vocabulary, at)
  run.run!
  Burl::Recipe::Schedule.record_by_hand(notes, acceptance, log, note, run, at, device).should be_true
end

private TR_REPORT = "Mon 5 Jan: run twice, and the second run changed lines 3 and 4 again, which the first had " \
                    "changed. This recipe is not safe to run twice."

describe "a scheduled recipe run twice in one day" do
  it "lists the run by hand, and says a recipe that undoes itself is not safe to run twice (e2-01)" do
    tr_setup(TR_UNSAFE) do |notes, recipe, acceptance, log|
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, TR_DAY, "device-a").map(&.outcome).should eq(["ran"])
      tr_by_hand(notes, recipe, acceptance, log, Time.utc(2099, 1, 5, 9, 30))
      rows = Burl::Recipe::Schedule.history(log, recipe.stable_id, "device-a")
      rows.map { |r| {r.occurrence, r.outcome, r.who, r.note} }.should eq([
        {"Mon 2099-01-05 07:00", "by hand 09:30", "this machine", "wrote 2 changes"},
        {"Mon 2099-01-05 07:00", "ran 07:01", "this machine", "wrote 2 changes"},
      ])
      Burl::Recipe::Schedule.history_notes(rows).should eq([TR_REPORT])
    end
  end

  it "says nothing of a recipe that is safe to run twice" do
    tr_setup(TR_SAFE) do |notes, recipe, acceptance, log|
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, TR_DAY, "device-a")
      tr_by_hand(notes, recipe, acceptance, log, Time.utc(2099, 1, 5, 9, 30))
      rows = Burl::Recipe::Schedule.history(log, recipe.stable_id, "device-a")
      rows[0].note.should eq("already done")
      Burl::Recipe::Schedule.history_notes(rows).should be_empty
    end
  end

  it "does not count two machines that each ran the occurrence" do
    tr_setup(TR_UNSAFE) do |notes, recipe, acceptance, log|
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, TR_DAY, "device-a")
      tr_by_hand(notes, recipe, acceptance, log, Time.utc(2099, 1, 5, 9, 30), "device-b")
      rows = Burl::Recipe::Schedule.history(log, recipe.stable_id, "device-a")
      Burl::Recipe::Schedule.history_notes(rows).none?(&.includes?("not safe to run twice")).should be_true
    end
  end

  it "keeps a run by hand out of every due-check" do
    tr_setup(TR_UNSAFE) do |notes, recipe, acceptance, log|
      tr_by_hand(notes, recipe, acceptance, log, Time.utc(2099, 1, 5, 6, 30))
      log.recorded_on?(recipe.stable_id, "2099-01-05").should be_false
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, TR_DAY, "device-a").map(&.outcome).should eq(["ran"])
    end
  end
end

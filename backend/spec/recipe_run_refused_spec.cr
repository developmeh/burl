require "./spec_helper"

# Note 3196: a step on a note an earlier step deleted or archived fails with
# the reason, by hand and on a schedule, and nothing raises out of the run.

private RFD_DAY = Time.utc(2026, 11, 18)

private def rfd_setup(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    old = notes.create(nil, "Old", "text", format: "markdown")
    recipe = notes.create(nil, "Sweep", body, format: "recipe")
    yield db, notes, old, recipe
  end
end

private def rfd_run(notes : Burl::Notes, recipe : Burl::Note) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(recipe.body, "recipe", vocabulary, recipe.id)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, RFD_DAY)
end

describe "a step on a note that was put away (note 3196)" do
  { {"Delete", "in Deleted"}, {"Archive", "archived"} }.each do |verb, word|
    body = %(Recipe: r\n  #{verb} [[Old]]\n  Rename [[Old]] to "new")

    it "fails the Rename after #{verb}, keeping the step before it" do
      rfd_setup(body) do |_, notes, old, recipe|
        run = rfd_run(notes, recipe)
        run.run!
        run.records[1].outcome.failed?.should be_true
        run.records[1].reason.not_nil!.should contain(%{("Old") is #{word} and read-only})
        notes.find(old.id).not_nil!.title.should eq("Old")
        notes.find(old.id).not_nil!.read_only?.should be_true
      end
    end

    it "records a scheduled run as failed at that step, after #{verb}" do
      rfd_setup(body.sub("Recipe: r", "Recipe: r\n  Schedule: every day at 07:00")) do |db, notes, _, recipe|
        acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
        acceptance.accept!(recipe.id)
        log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
        done = Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a", nil)
        done.map { |d| {d.outcome, d.written} }.should eq([{"failed", 1}])
        reason = done[0].reason.not_nil!
        reason.should contain(%{("Old") is #{word} and read-only})
        reason.should_not start_with("stopped by an error")
      end
    end
  end

  it "says in the preview why a Rename of a note already deleted would fail" do
    rfd_setup(%(Recipe: r\n  Rename [[Old]] to "new")) do |_, notes, old, recipe|
      run = rfd_run(notes, recipe)
      Burl::Deleted.trash!(notes, old.id)
      said = run.preview.compact_map(&.reason).join(" ")
      said.should contain("would fail: ")
      said.should contain("is in Deleted and read-only")
    end
  end
end

require "./spec_helper"

# Epic RECIPES 2: what a recipe does not do with a whole note
# (burl-coordinator, 2026-12-22; note 2898). It deletes no guidance, since
# that would change what an assistant obeys. A note with an open question is
# deleted when a person presses Run, and the preview says so; on a schedule,
# where nobody would see the question leave the list, the step stops. Archive
# runs like any other step (Paul, 2026-12-22, and REVIEW 2441). Each example
# says what was predicted.

private WL_ASKS = "## Which color? {single}\n\n- [ ] Red\n- [ ] Blue"

private def wl_run(notes : Burl::Notes, steps : String, scheduled : Bool = false) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22), pressed: !scheduled)
end

private def wl_reasons(run : Burl::Recipe::Run) : Array(String)
  run.records.compact_map(&.reason)
end

private def wl_gone?(notes : Burl::Notes, id : Int64) : Bool
  notes.find(id).not_nil!.archived? || Burl::Deleted.deleted?(notes, id)
end

describe "Guidance and a recipe that deletes" do
  {"Delete" => "delete"}.each do |word, does|
    # Predicted: neither the note that has it nor the one above it goes.
    it "is not taken by #{word}, nor is a note it is under" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        top = notes.create(nil, "Top").id
        rules = notes.create(notes.create(top, "Middle").id, "Rules").id
        Burl::Guidance.new(db.db).set(rules, ["Ask first."])
        {"Rules" => "Rules has guidance, so a recipe cannot #{does} it",
         "Top"   => "Rules, under Top, has guidance, so a recipe cannot #{does} Top"}.each do |title, reason|
          run = wl_run(notes, "  #{word} [[#{title}]]")
          run.preview.map(&.reason).should eq ["would fail: #{reason}"]
          run.run!
          wl_reasons(run).should eq [reason]
        end
        notes.find(top).not_nil!.parent_id.should be_nil
        wl_gone?(notes, rules).should be_false
      end
    end

    # Predicted: a note beside guidance, or under it, goes as before.
    it "does not keep a note under it from #{word}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        rules = notes.create(nil, "Rules").id
        page = notes.create(rules, "Page").id
        Burl::Guidance.new(db.db).set(rules, ["Ask first."])
        run = wl_run(notes, "  #{word} [[Page]]")
        run.run!
        wl_reasons(run).should be_empty
        notes.find(page).not_nil!.parent_id.should_not eq rules
      end
    end
  end
end

# Predicted: Archive has no stop of its own, on a schedule either.
describe "Archive in a scheduled recipe" do
  it "takes a note with guidance and an open question, and one above it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top = notes.create(nil, "Top").id
      plan = notes.create(top, "Plan", format: "markdown", body: WL_ASKS).id
      Burl::Guidance.new(db.db).set(plan, ["Ask first."])
      run = wl_run(notes, "  Archive [[Top]]", scheduled: true)
      run.preview.flat_map(&.changes).map(&.field).should_not contain "question"
      run.run!
      wl_reasons(run).should be_empty
      {top, plan}.each { |id| notes.find(id).not_nil!.archived?.should be_true }
    end
  end
end

describe "An open question and a recipe that deletes" do
  {"Delete" => "deletes"}.each do |word, does|
    # Predicted: the count is of the note that asks, under the one named.
    it "is counted in the preview of #{word}, and goes when a person runs it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        top = notes.create(nil, "Top").id
        plan = notes.create(top, "Plan", format: "markdown", body: "#{WL_ASKS}\n\n## Sure? {multi}\n\n- [ ] Yes\n\n## Old? {single}\n\n- [x] Yes").id
        run = wl_run(notes, "  #{word} [[Top]]")
        run.preview.flat_map(&.changes).select(&.field.== "question").map { |change| {change.note_id, change.after} }
          .should eq [{plan, "2 open questions"}]
        run.run!
        wl_reasons(run).should be_empty
        wl_gone?(notes, top).should be_true
      end
    end

    # Predicted: an answered question, and one closed as stale, keep nothing.
    it "stops #{word} on a schedule, and an answered one does not" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        plan = notes.create(nil, "Plan", format: "markdown", body: WL_ASKS).id
        run = wl_run(notes, "  #{word} [[Plan]]", scheduled: true)
        run.run!
        wl_reasons(run).should eq ["Plan has 1 open question, and a scheduled recipe #{does} no note that has one"]
        wl_gone?(notes, plan).should be_false
        notes.set_body(plan, "#{WL_ASKS.sub("[ ] Red", "[x] Red")}\n\n## Old? {single stale}\n\n- [ ] Yes")
        again = wl_run(notes, "  #{word} [[Plan]]", scheduled: true)
        again.run!
        wl_reasons(again).should be_empty
        wl_gone?(notes, plan).should be_true
      end
    end
  end

  # Predicted: the scheduler's own run is a scheduled one.
  it "stops the run the schedule starts" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", format: "markdown", body: WL_ASKS).id
      recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Delete [[Plan]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 7, 1), "device-a").map(&.outcome).should eq ["failed"]
      wl_gone?(notes, plan).should be_false
    end
  end
end

# Predicted: a run previews each step first, so the check in the write itself
# is reached only by a call without a run, with a run's arguments.
describe "Delete called with a recipe run's arguments" do
  {"delete.note" => "n"}.each do |name, slot|
    it "stop in #{name} itself for guidance, and for an open question on a schedule" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        rules = notes.create(nil, "Rules").id
        plan = notes.create(nil, "Plan", format: "markdown", body: WL_ASKS).id
        Burl::Guidance.new(db.db).set(rules, ["Ask first."])
        verb = Burl::Verbs.find(name).not_nil!
        args = ->(id : Int64) { Burl::Verbs::Args.new(JSON.parse(%({"#{slot}":#{id},"_run_today":"2026-12-22"}))) }
        expect_raises(Burl::Verbs::Refused, "Rules has guidance") { verb.run(notes, args.call(rules)) }
        expect_raises(Burl::Verbs::Refused, "Plan has 1 open question") { verb.run(notes, args.call(plan)) }
        {rules, plan}.each { |id| wl_gone?(notes, id).should be_false }
      end
    end
  end
end

# Predicted: a due line in a todo.txt note runs its recipe as a schedule
# does. Both go through one run (`Schedule.run_occurrence`), which the
# window's tick, the timer and `run-due` all call.
describe "A recipe a due todo.txt line runs" do
  it "is a scheduled one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", format: "markdown", body: WL_ASKS).id
      recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Delete [[Plan]]", format: "recipe")
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05", format: "todotxt")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      # The line is a person's, so it starts its recipe by itself.
      spec_typed!(notes, acceptance, todo.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      done.map(&.outcome).should eq ["failed"]
      done[0].reason.to_s.should contain "Plan has 1 open question"
      wl_gone?(notes, plan).should be_false
    end
  end

  # Predicted: a run whose maker says nothing is one nobody watches, so a
  # runner added later gets the stricter rules until it says otherwise
  # (security-coordinator, 2026-12-22).
  it "is what a run is that does not say a person pressed it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", format: "markdown", body: WL_ASKS)
      body = "Recipe: R\n  Delete [[Plan]]"
      recipe = notes.create(nil, "R", body: body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
      run = Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22))
      run.run!
      wl_reasons(run).size.should eq 1
    end
  end

  # Predicted: neither hidden argument can be a verb's own slot, so no
  # recipe's words set one.
  it "has hidden arguments no verb can name" do
    {"_run_today", "_run_pressed"}.each do |name|
      expect_raises(BurlRecipe::BadPattern, "names starting with _ are burl's") { BurlRecipe::Pattern.slots("Log {#{name}: text}") }
    end
  end
end

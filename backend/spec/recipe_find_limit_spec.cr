require "./spec_helper"
require "./support/recipe_wire"

# Note 3044: a run nobody pressed, whose recipe finds across the notebook,
# changes at most 100 notes or writes nothing, and `Limit: N found notes`
# raises the number. It deletes, moves and archives nothing yet. The notes
# under one a sent recipe moves count against its limit.

private MORE = "it would change more than 100 notes, the limit for a recipe that finds across the notebook, so it wrote nothing"

private record Limited, notes : Burl::Notes, linking : Array(Int64), shelf : Int64,
  done : Array(Burl::Recipe::Schedule::Done)

# A run log that lets a spec write between a run's claim, made once the
# recipe was read, and the run itself.
private class Meddled < Burl::Recipe::Schedule::TableRunLog
  property meddle : Proc(Nil)? = nil

  def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
             ran_at : String, recipe_hash : String) : Bool
    super.tap { meddle.try(&.call) }
  end
end

# `linking` notes in Box hold one task that links the Roadmap. A scheduled
# recipe of `lines` is accepted and run.
private def limited(linking : Int32, lines : Array(String), & : Limited ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Roadmap", body: "the plan")
    shelf = notes.create(nil, "Shelf")
    box = notes.create(nil, "Box")
    ids = (1..linking).map { |i| notes.create(box.id, "Page #{i}", body: "see [[Roadmap]]", format: "todotxt").id }
    text = (["Recipe: Rank them", "  Schedule: every day at 07:00"] + lines.map { |l| "  #{l}" }).join('\n')
    recipe = notes.create(nil, "Rank them", body: text, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
    done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a")
    yield Limited.new(notes, ids, shelf.id, done)
  end
end

private def outcome(run : Limited) : Array({String, String?})
  run.done.map { |d| {d.outcome, d.reason} }
end

private def ranked(run : Limited) : Int32
  run.linking.count { |id| run.notes.find(id).not_nil!.body.starts_with?("(A) ") }
end

private def rank(where : String = "") : Array(String)
  ["Find note linking to [[Roadmap]]#{where} as pages", "Find task in pages as calls", "Set priority of calls to \"A\""]
end

private MOVE = ["Find note linking to [[Roadmap]] as pages", "Move pages under [[Shelf]]"]

describe "a scheduled recipe that finds across the notebook" do
  it "changes 100 found notes" do
    limited(100, rank) do |run|
      outcome(run).should eq([{"ran", nil}])
      ranked(run).should eq(100)
    end
  end

  it "writes nothing when it would change 101" do
    limited(101, rank) do |run|
      outcome(run).should eq([{"failed", MORE}])
      run.done[0].written.should eq(0)
      ranked(run).should eq(0)
    end
  end

  it "takes back an earlier step's writes when a later one goes over" do
    limited(100, ["Add text \"seen\" to [[Shelf]]"] + rank) do |run|
      outcome(run).should eq([{"failed", MORE}])
      ranked(run).should eq(0)
      run.notes.find(run.shelf).not_nil!.body.should eq("")
    end
  end

  it "goes as far as its Limit: line says" do
    limited(101, ["Limit: 101 found notes"] + rank) do |run|
      outcome(run).should eq([{"ran", nil}])
      ranked(run).should eq(101)
    end
  end

  # The limit is for a find with no `in`.
  it "is not held to it when it finds only under one note" do
    limited(101, rank(" in [[Box]]")) do |run|
      outcome(run).should eq([{"ran", nil}])
      ranked(run).should eq(101)
    end
  end

  it "does not delete, move or archive by itself, and names the step" do
    # Archive takes one note, not a list, so it names one.
    ["Delete pages", "Move pages under [[Shelf]]", "Archive [[Shelf]]"].each do |step|
      limited(1, ["Find note linking to [[Roadmap]] as pages", step]) do |run|
        outcome(run).should eq([{"failed", "line 4: #{BurlRecipe::Find::PRESS_RUN}"}])
        run.done[0].written.should eq(0)
        run.notes.children(run.shelf).should be_empty
        note = run.notes.find(run.linking[0]).not_nil!
        note.archived?.should be_false
        run.notes.find(run.shelf).not_nil!.archived?.should be_false
        Burl::Deleted.deleted?(run.notes, note.id).should be_false
      end
    end
  end

  it "marks that step when the recipe is read, without stopping a run by hand" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Roadmap", body: "the plan")
      notes.create(nil, "Shelf")
      body = "Recipe: Shelve\n  #{MOVE[0]}\n  #{MOVE[1]}"
      recipe = notes.create(nil, "Shelve", body: body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      marks = Burl::Recipe.marks(body, "recipe", vocabulary, recipe.id)
      marks.map { |m| {m.line, m.message, m.info} }.should eq([{3, BurlRecipe::Find::PRESS_RUN_MARK, true}])
      Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).should be_empty
    end
  end
end

describe "a sent recipe that finds across the notebook" do
  it "counts the notes under one it moves" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(notes_written: 2))
      notes.create(nil, "Roadmap", body: "the plan")
      shelf = notes.create(nil, "Shelf")
      page = notes.create(nil, "Page", body: "see [[Roadmap]]")
      notes.create(page.id, "One")
      notes.create(page.id, "Two")
      answer = wire_run(tools, wire_recipe(MOVE[0], MOVE[1]))
      answer.status.should eq("failed")
      answer.reason.should eq("the run would change 3 notes, and the limit is 2; it wrote nothing")
      notes.children(shelf.id).should be_empty
    end
  end
end

# A sent recipe may delete what it finds, and its own time limit holds it
# (note 2955). Each look at this clock is 100 ms later than the last, so the
# 2 s run out part way through the list.
describe "a sent recipe that deletes what it finds and takes too long" do
  it "writes nothing, and says which limit and what to do" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      now = Time.instant
      clock = -> { now += 100.milliseconds }
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(clock: clock))
      notes.create(nil, "Roadmap", body: "the plan")
      ids = (1..100).map { |i| notes.create(nil, "Page #{i}", body: "see [[Roadmap]]").id }
      answer = wire_run(tools, wire_recipe(MOVE[0], "Delete pages"))
      answer.status.should eq("failed")
      answer.reason.should eq("the run took longer than 2.0 s, so it wrote nothing; find fewer notes")
      ids.count { |id| Burl::Deleted.deleted?(notes, id) }.should eq(0)
    end
  end
end

describe "a scheduled recipe that finds across the notebook, changed after it was read" do
  it "writes nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Roadmap", body: "the plan")
      page = notes.create(nil, "Page", body: "see [[Roadmap]]", format: "todotxt")
      text = (["Recipe: Rank them", "  Schedule: every day at 07:00"] + rank.map { |l| "  #{l}" }).join('\n')
      recipe = notes.create(nil, "Rank them", body: text, format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Meddled.new(db.db)
      log.meddle = -> { notes.set_body(recipe.id, "#{text}\n  Add text \"more\" to [[Roadmap]]") }
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a")
      done.map { |d| {d.outcome, d.reason} }.should eq([{"skipped", "Rank them is not accepted on this machine"}])
      notes.find(page.id).not_nil!.body.should eq("see [[Roadmap]]")
    end
  end
end

describe "a scheduled recipe that finds across the notebook and holds it too long" do
  it "writes nothing and says so" do
    most = Burl::Recipe::Schedule::Started.held_most
    begin
      Burl::Recipe::Schedule::Started.held_most = Time::Span.zero
      limited(3, rank) do |run|
        outcome(run).should eq([{"failed", "it kept the notebook busy for more than 0 seconds, so it wrote nothing. Find fewer notes, or press run."}])
        run.done[0].written.should eq(0)
        ranked(run).should eq(0)
      end
    ensure
      Burl::Recipe::Schedule::Started.held_most = most
    end
  end
end

describe "a scheduled recipe that finds across the notebook, its later steps" do
  # The write to Shelf makes a note over the number the earlier writes to the
  # found notes allow, and a step that waited on an earlier one goes over.
  it "takes all of it back when a later step goes over" do
    lines = ["Find note linking to [[Roadmap]] as pages", "Add text \"one more\" to [[Page 1]]",
             "Add text \"seen\" to [[Shelf]]", "Find task in pages as calls", "Set priority of calls to \"A\""]
    limited(100, lines) do |run|
      outcome(run).should eq([{"failed", MORE}])
      ranked(run).should eq(0)
      run.notes.find(run.shelf).not_nil!.body.should eq("")
      run.notes.find(run.linking[0]).not_nil!.body.should eq("see [[Roadmap]]")
    end
  end

  # A verb note has no such line: it is a problem there, and the recipe that
  # calls it does not run.
  it "is not raised by a Limit: line in a verb note it calls" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Roadmap", body: "the plan")
      ids = (1..101).map { |i| notes.create(nil, "Page #{i}", body: "see [[Roadmap]]", format: "todotxt").id }
      verb = "Verb: Rank {x: notes}\n  Doc: Ranks.\n  x: The notes.\n  Limit: 500 found notes\n" \
             "  Find task in x as calls\n  Set priority of calls to \"A\""
      made = notes.create(nil, "Rank", body: verb, format: "recipe")
      Burl::Recipe.lint(verb, "recipe", Burl::Recipe::Vocabulary.of(notes), made.id).map { |m| {m.line, m.message} }
        .should eq([{4, "No verb reads this step."}])
      text = "Recipe: Rank them\n  Schedule: every day at 07:00\n  Find note linking to [[Roadmap]] as pages\n  Rank pages"
      recipe = notes.create(nil, "Rank them", body: text, format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      done = Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a")
      done.map { |d| {d.outcome, d.reason} }.should eq([{"failed", "1 problem"}])
      ids.count { |id| notes.find(id).not_nil!.body.starts_with?("(A) ") }.should eq(0)
    end
  end
end

private WIDE = "Recipe: Wide\n  Find note linking to [[Roadmap]] as pages"

private def wide(body : String = WIDE, & : Burl::Database, Burl::Notes, Burl::Recipe::Acceptance, Int64 ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Roadmap", body: "the plan")
    recipe = notes.create(nil, "Wide", body: body, format: "recipe")
    yield db, notes, Burl::Recipe::Acceptance.new(db.db, notes, "device-a"), recipe.id
  end
end

describe "an accept of a recipe that finds across the notebook" do
  # As a burl that did not know the step would have signed it.
  it "does not cover it without saying so, and covers it once accepted here" do
    scheduled = WIDE.sub("\n", "\n  Schedule: every day at 07:00\n")
    wide(scheduled) do |db, notes, acceptance, recipe|
      note = notes.find(recipe).not_nil!
      notebook = db.db.query_one("SELECT id FROM notebook_identity", as: String)
      hash = Burl::Merkle.bin(acceptance.hash_of(note.body))
      at = Burl::AcceptSignature.now
      Burl::AcceptSignature.ready!
      claim = Burl::Recipe::Acceptance.claim(notebook, note.stable_id, hash, "{}", "device-a", at)
      db.db.exec("INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature) " \
                 "VALUES (?, ?, ?, ?, ?, ?)", note.stable_id, "device-a", hash, "{}", at, Burl::AcceptSignature.sign(claim))
      acceptance.accepted?(recipe).should be_false
      log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
      ran = -> { Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 12), "device-a") }
      ran.call.map { |d| {d.outcome, d.reason} }.should eq([{"skipped", "Wide is not accepted on this machine"}])
      acceptance.accept!(recipe)
      acceptance.accepted?(recipe).should be_true
    end
  end

  it "is what a typed save makes" do
    wide("") do |_, notes, acceptance, recipe|
      acceptance.vouching(recipe, WIDE, "") { notes.set_body(recipe, WIDE) }
      acceptance.accepted?(recipe).should be_true
    end
  end

  # burl rewrites the step's heading name itself, and keeps the accept.
  it "is carried when a heading a later step names is renamed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Roadmap", body: "the plan")
      plan = notes.create(nil, "Plan", body: "## Costs", format: "markdown")
      body = "#{WIDE}\n  Add text \"New\" to heading named \"Costs\" in [[Plan]]"
      body = Burl::Recipe::PlaceRefs.bind(notes, body) || body
      recipe = notes.create(nil, "Wide", body: body, format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id)
      notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), "## Spend"} })
      notes.find(recipe.id).not_nil!.body.should contain("Spend")
      acceptance.accepted?(recipe.id).should be_true
    end
  end
end

describe "a sent recipe that only finds and counts" do
  it "answers while another process holds the write" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = wire_tools(notes, db)
      notes.create(nil, "Roadmap", body: "the plan")
      notes.create(nil, "Page", body: "see [[Roadmap]]")
      other = DB.open("sqlite3://#{db.path}")
      begin
        other.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          answer = wire_run(tools, wire_recipe(MOVE[0], "Count pages as n"))
          conn.exec "ROLLBACK"
          answer.status.should eq("ran")
        end
      ensure
        other.close
      end
    end
  end
end

require "./spec_helper"
require "./support/recipe_wire"

# Note 3044: a run nobody pressed, whose recipe finds across the notebook,
# changes at most 100 notes or writes nothing, and `Limit: N found notes`
# raises the number. It deletes, moves and archives nothing yet. The notes
# under one a sent recipe moves count against its limit.

private MORE = "it would change more than 100 notes, the limit for a recipe that finds across the notebook, so it wrote nothing"

private record Limited, notes : Burl::Notes, linking : Array(Int64), shelf : Int64,
  done : Array(Burl::Recipe::Schedule::Done)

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
    ["Delete pages", "Move pages under [[Shelf]]", "Archive pages"].each do |step|
      limited(1, ["Find note linking to [[Roadmap]] as pages", step]) do |run|
        outcome(run).should eq([{"failed", "line 4: #{BurlRecipe::Find::PRESS_RUN}"}])
        run.done[0].written.should eq(0)
        run.notes.children(run.shelf).should be_empty
        note = run.notes.find(run.linking[0]).not_nil!
        note.archived.should be_false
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
      marks.map { |m| {m.line, m.message, m.info} }.should eq([{3, BurlRecipe::Find::PRESS_RUN, true}])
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

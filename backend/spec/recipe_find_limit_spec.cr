require "./spec_helper"
require "./support/recipe_wire"

# Note 3044: a run nobody pressed, whose recipe finds across the notebook,
# changes at most 100 notes or writes nothing. The notes under one it moves
# or deletes count too, and `Limit: N found notes` raises the number.

private MORE = "it would change more than 100 notes, the limit for a recipe that finds across the notebook, so it wrote nothing"

private record Limited, notes : Burl::Notes, linking : Array(Int64), shelf : Int64,
  done : Array(Burl::Recipe::Schedule::Done)

# `linking` notes in Box link the Roadmap, the first with `under` notes in
# it. A scheduled recipe of `lines` is accepted and run.
private def limited(linking : Int32, lines : Array(String), under : Int32 = 0, & : Limited ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Roadmap", body: "the plan")
    shelf = notes.create(nil, "Shelf")
    box = notes.create(nil, "Box")
    ids = (1..linking).map { |i| notes.create(box.id, "Page #{i}", body: "see [[Roadmap]]").id }
    (1..under).each { |i| notes.create(ids[0], "Under #{i}") }
    text = (["Recipe: Shelve them", "  Schedule: every day at 07:00"] + lines.map { |l| "  #{l}" }).join('\n')
    recipe = notes.create(nil, "Shelve them", body: text, format: "recipe")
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

private def shelved(run : Limited) : Int32
  run.notes.children(run.shelf).size
end

private MOVE = ["Find note linking to [[Roadmap]] as pages", "Move pages under [[Shelf]]"]

describe "a scheduled recipe that finds across the notebook" do
  it "changes 100 found notes" do
    limited(100, MOVE) do |run|
      outcome(run).should eq([{"ran", nil}])
      shelved(run).should eq(100)
    end
  end

  it "writes nothing when it would change 101" do
    limited(101, MOVE) do |run|
      outcome(run).should eq([{"failed", MORE}])
      run.done[0].written.should eq(0)
      shelved(run).should eq(0)
    end
  end

  it "counts the notes under one it deletes" do
    limited(1, ["Find note linking to [[Roadmap]] as pages", "Delete pages"], under: 100) do |run|
      outcome(run).should eq([{"failed", MORE}])
      Burl::Deleted.deleted?(run.notes, run.linking[0]).should be_false
    end
  end

  it "takes back an earlier step's writes when a later one goes over" do
    lines = ["Find note linking to [[Roadmap]] as pages", "Add text \"seen\" to [[Shelf]]", "Move pages under [[Shelf]]"]
    limited(100, lines) do |run|
      outcome(run).should eq([{"failed", MORE}])
      shelved(run).should eq(0)
      run.notes.find(run.shelf).not_nil!.body.should eq("")
    end
  end

  it "goes as far as its Limit: line says" do
    limited(101, ["Limit: 101 found notes"] + MOVE) do |run|
      outcome(run).should eq([{"ran", nil}])
      shelved(run).should eq(101)
    end
  end

  # The limit is for a find with no `in`.
  it "is not held to it when it finds only under one note" do
    limited(101, ["Find note linking to [[Roadmap]] in [[Box]] as pages", "Move pages under [[Shelf]]"]) do |run|
      outcome(run).should eq([{"ran", nil}])
      shelved(run).should eq(101)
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

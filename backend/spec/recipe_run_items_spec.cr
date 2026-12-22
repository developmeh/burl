require "./spec_helper"

# Plan 430 RL5 (ADR-0064, ruling 9; REVIEW 2150 Q3, option A): a scheduled
# run lists each task it moved in its record's `detail`, as `items`, with
# no format change. AC 4: two copies that each run the recipe while apart,
# then drain both ways, end with the task twice in Today and two run
# records, each listing its items, and two rows for each task in Moved.
# Each example says what was predicted.

private RI_RECIPE = "Recipe: Move home tasks to Today\n" \
                    "  Schedule: every day at 07:00\n" \
                    "  Tasks of [[Inbox]] with status \"open\" as inbox\n" \
                    "  Tasks of inbox with project \"home\" as home\n" \
                    "  Tasks of home not in [[Moved]] as new\n" \
                    "  Move and log new to [[Today]]\n\n" \
                    "Verb: Move and log {items: tasks} to {dest: note}\n" \
                    "  Doc: Moves the tasks into a note and logs each in Moved.\n" \
                    "  items: the tasks to move\n" \
                    "  dest: where they go\n" \
                    "  Move items to dest\n" \
                    "  Add rows to [[Moved]] from items"

private def ri_setup(db : Burl::Database) : Burl::Note
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nCall plumber +home\nRead a book +fun")
  notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
  notes.create(nil, "Moved", format: "markdown", body: "| Task | Date |\n| --- | --- |")
  notes.create(nil, "Move home tasks", body: RI_RECIPE, format: "recipe")
end

# Runs whatever is due at 09:00 on 2099-01-05 as `device`, after this
# device accepts the recipe.
private def ri_run(db : Burl::Database, recipe_stable_id : String, device : String) : Array(Burl::Recipe::Schedule::Done)
  notes = Burl::Notes.new(db.db)
  recipe = notes.all.find(&.stable_id.== recipe_stable_id).not_nil!
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes, device)
  acceptance.accept!(recipe.id)
  log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
  Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), device)
end

private def ri_body(db : Burl::Database, title : String) : String
  Burl::Notes.new(db.db).all.find(&.title.== title).not_nil!.body
end

private def ri_items(db : Burl::Database) : Array({String, Array(String)})
  rows = [] of {String, Array(String)}
  db.db.query("SELECT device, detail FROM recipe_runs ORDER BY device") do |rs|
    rs.each do
      device, detail = rs.read(String), rs.read(String)
      rows << {device, JSON.parse(detail)["items"]?.try(&.as_a.map(&.as_s)) || [] of String}
    end
  end
  rows
end

describe "a scheduled run's items (plan 430, RL5)" do
  # Predicted: the run moves both +home tasks, logs each in Moved dated
  # the occurrence's day, and its record's detail lists each task once, in
  # order, beside what it wrote.
  it "lists each task it moved in its record" do
    with_test_db do |db|
      recipe = ri_setup(db)
      done = ri_run(db, recipe.stable_id, "device-a")
      done.map(&.outcome).should eq(["ran"])
      ri_body(db, "Today").should eq("Walk +health\nBuy stamps +home\nCall plumber +home")
      ri_body(db, "Moved").should eq("| Task | Date |\n| --- | --- |\n| Buy stamps +home | 2099-01-05 |\n| Call plumber +home | 2099-01-05 |")
      ri_items(db).should eq([{"device-a", ["Buy stamps +home", "Call plumber +home"]}])
      JSON.parse(db.db.scalar("SELECT detail FROM recipe_runs").as(String))["written"].as_i.should eq(1)
    end
  end

  # Predicted: Moved has the task with a pipe, which a cell spells `\|`, so
  # `not in [[Moved]]` leaves it out and only the other one moves.
  it "finds a task with a pipe in the table that has it" do
    with_test_db do |db|
      recipe = ri_setup(db)
      notes = Burl::Notes.new(db.db)
      notes.set_body(notes.all.find!(&.title.== "Inbox").id, "Tea | milk +home\nCall plumber +home")
      notes.set_body(notes.all.find!(&.title.== "Moved").id, "| Task | Date |\n| --- | --- |\n| Tea \\| milk +home | 2099-01-04 |")
      ri_run(db, recipe.stable_id, "device-a").map(&.outcome).should eq(["ran"])
      ri_body(db, "Inbox").should eq("Tea | milk +home")
      ri_body(db, "Today").should eq("Walk +health\nCall plumber +home")
    end
  end

  # Predicted (AC 4): each copy moves and logs both tasks while apart.
  # Draining both ways keeps both appends to Today and to Moved, so each
  # task is there twice in each,
  # Inbox keeps only Read a book, and each copy holds both devices'
  # records, each listing the two tasks.
  it "keeps both copies' moves and both records when two copies run apart and drain both ways" do
    with_test_db do |home|
      recipe = ri_setup(home)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        ri_run(copy, recipe.stable_id, "device-b").map(&.outcome).should eq(["ran"])
        copy.save
        copy.close
        ri_run(home, recipe.stable_id, "device-a").map(&.outcome).should eq(["ran"])
        home.save
        home.import_from!(copy_path)
        home.save
        copy = Burl::Database.open(copy_path)
        copy.import_from!(home.path)
        copy.save
        [home, copy].each do |db|
          today = ri_body(db, "Today").split('\n')
          today.count("Buy stamps +home").should eq(2)
          today.count("Call plumber +home").should eq(2)
          moved = ri_body(db, "Moved").split('\n')
          moved.count(&.starts_with?("| Buy stamps +home |")).should eq(2)
          moved.count(&.starts_with?("| Call plumber +home |")).should eq(2)
          ri_body(db, "Inbox").should eq("Read a book +fun")
          ri_items(db).should eq([
            {"device-a", ["Buy stamps +home", "Call plumber +home"]},
            {"device-b", ["Buy stamps +home", "Call plumber +home"]},
          ])
        end
        copy.close
      end
    end
  end
end

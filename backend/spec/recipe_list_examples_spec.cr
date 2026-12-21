require "./spec_helper"

# Plan 430, RL8 unit 5: the slice's three examples, run in a real
# notebook. `Attachments of {n: note}` reads a note's attached files as a
# list (AC 11, *Clear the inbox files*); a person's own verb makes a page
# for each row of a table (AC 11, *Add the team*); and two copies each
# file the new tasks while apart, then drain both ways (AC 12). Each
# example says what was predicted.

private def le_run(notes : Burl::Notes, body : String, today = Time.utc(2026, 12, 20)) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, steps, vocabulary, today)
end

private def le_files(notes : Burl::Notes, id : Int64) : Array(String)
  notes.attachments.list(id).map(&.filename)
end

private LE_MOVE_EACH = "Verb: Move each of {file: attachment} to {dest: note}\n" \
                       "  Doc: Moves one file to a note.\n" \
                       "  file: the file, with the note it is on\n" \
                       "  dest: where it goes\n" \
                       "  Move attachment file of [[Inbox]] to dest\n" \
                       "\n" \
                       "Verb: Move each of {files: attachments} to {dest: note}\n" \
                       "  Doc: Moves the first file, then goes on with the rest.\n" \
                       "  files: the files left\n" \
                       "  dest: where they go\n" \
                       "  Decompose files as file and others\n" \
                       "  Move each of file to dest\n" \
                       "  Move each of others to dest\n" \
                       "\n" \
                       "Verb: Move each of {files: no attachments} to {dest: note}\n" \
                       "  Doc: No file is left.\n" \
                       "  files: the empty list\n" \
                       "  dest: unused"

private LE_CLEAR = "Recipe: Clear the inbox files\n" \
                   "  Attachments of [[Inbox]] as files\n" \
                   "  Move each of files to [[Screenshots]]"

private def le_inbox(notes : Burl::Notes, files = ["a.png", "b.png"]) : {Burl::Note, Burl::Note}
  inbox = notes.create(nil, "Inbox", format: "markdown", body: "Files to sort.")
  shots = notes.create(nil, "Screenshots", format: "markdown", body: "Pictures")
  files.each { |name| notes.attachments.add_sqlar(inbox.id, name, "png".to_slice) }
  notes.create(nil, "Move each of", body: LE_MOVE_EACH, format: "recipe")
  {inbox, shots}
end

describe "Attachments of, in a notebook (plan 430, RL8 unit 5)" do
  # Predicted: Inbox's two files, in the order its attachment list gives
  # them, each on Inbox; nothing is written.
  it "reads a note's attached files as a list" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, _ = le_inbox(notes, ["b.png", "a.png"])
      run = le_run(notes, "Recipe: R\n  Attachments of [[Inbox]] as files")
      run.run!
      run.status.done?.should be_true
      files = run.bindings["files"].as(BurlRecipe::Attachments)
      files.item_labels.should eq(["a.png", "b.png"])
      files.items.map(&.note).uniq.should eq([inbox.id])
      le_files(notes, inbox.id).should eq(["a.png", "b.png"])
    end
  end

  it "reads a note with no files as an empty list" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      le_inbox(notes, [] of String)
      run = le_run(notes, "Recipe: R\n  Attachments of [[Inbox]] as files")
      run.run!
      run.bindings["files"].as(BurlRecipe::Attachments).noun.should eq("0 files")
    end
  end

  # AC 11: every file on Inbox moves to Screenshots, and one undo puts
  # both back.
  it "moves every file of Inbox to Screenshots, and undoes it in one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, shots = le_inbox(notes)
      run = le_run(notes, LE_CLEAR)
      run.run!
      {run.status.to_s, run.records.find(&.outcome.failed?).try(&.reason)}.should eq({"Done", nil})
      le_files(notes, inbox.id).should be_empty
      le_files(notes, shots.id).should eq(["a.png", "b.png"])
      run.undo!
      le_files(notes, inbox.id).should eq(["a.png", "b.png"])
      le_files(notes, shots.id).should be_empty
    end
  end

  # Predicted (REVIEW 2468 item 4, (b)): Screenshots already has b.png, so
  # moving it is refused, the call fails, and a.png has not moved either.
  it "moves all of the files or none" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox, shots = le_inbox(notes)
      notes.attachments.add_sqlar(shots.id, "b.png", "png".to_slice)
      run = le_run(notes, LE_CLEAR)
      run.run!
      run.status.failed?.should be_true
      le_files(notes, inbox.id).should eq(["a.png", "b.png"])
      le_files(notes, shots.id).should eq(["b.png"])
    end
  end
end

private LE_TEAM = "Recipe: Add the team\n" \
                  "  Rows of [[Team]] as team\n" \
                  "  Make pages for team under [[People]]\n" \
                  "\n" \
                  "Verb: Make pages for {person: row} under {parent: note}\n" \
                  "  Doc: Makes one person's page from the Person template.\n" \
                  "  person: one row of the team table\n" \
                  "  parent: the note the page goes under\n" \
                  "  Make note \"{name}\" under parent from template [[Person]] with person\n" \
                  "\n" \
                  "Verb: Make pages for {team: rows} under {parent: note}\n" \
                  "  Doc: Makes the first person's page, then goes on with the rest.\n" \
                  "  team: the rows left\n" \
                  "  parent: the note the pages go under\n" \
                  "  Decompose team as person and others\n" \
                  "  Make pages for person under parent\n" \
                  "  Make pages for others under parent\n" \
                  "\n" \
                  "Verb: Make pages for {team: no rows} under {parent: note}\n" \
                  "  Doc: No one is left.\n" \
                  "  team: the empty list\n" \
                  "  parent: unused"

describe "Add the team, a person's own verb over rows (plan 430, RL8 unit 5)" do
  # AC 11: a page under People for each row of Team, in the table's
  # order, each from Person with its row's due.
  it "makes a page under People for each row of Team" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Team", format: "markdown",
        body: "| name | due |\n| --- | --- |\n| Ana | 2026-12-01 |\n| Ben | 2026-12-02 |")
      people = notes.create(nil, "People", format: "markdown", body: "")
      notes.create(nil, "Person", format: "markdown", body: "Due: {due}")
      run = le_run(notes, LE_TEAM)
      run.run!
      {run.status.to_s, run.records.find(&.outcome.failed?).try(&.reason)}.should eq({"Done", nil})
      made = notes.children(people.id)
      made.map(&.title).should eq(["Ana", "Ben"])
      made.map(&.body).should eq(["Due: 2026-12-01", "Due: 2026-12-02"])
    end
  end

  # Predicted: a bound name in the title is filled by the run before the
  # step reaches Make note, as in any quote, so the column check sees only
  # the row's fields: `{parent}`, the verb's note slot, is People.
  it "fills a bound name in the title beside the row's fields" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Team", format: "markdown",
        body: "| name | due |\n| --- | --- |\n| Ana | 2026-12-01 |\n| Ben | 2026-12-02 |")
      people = notes.create(nil, "People", format: "markdown", body: "")
      notes.create(nil, "Person", format: "markdown", body: "Due: {due}")
      run = le_run(notes, LE_TEAM.sub(%("{name}"), %("{name} of {parent}")))
      run.run!
      {run.status.to_s, run.records.flat_map(&.leaves).find(&.outcome.failed?).try(&.reason)}.should eq({"Done", nil})
      notes.children(people.id).map(&.title).should eq(["Ana of People", "Ben of People"])
    end
  end

  # Predicted (RL8 unit 5): lint leaves a row's fields to the run when a
  # name holds the row, so a title naming a column the table has not got
  # fails the run with the verb's reason, naming the column, and no page
  # is made.
  it "fails at run on a column the row has not got, naming it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Team", format: "markdown",
        body: "| name | due |\n| --- | --- |\n| Ana | 2026-12-01 |\n| Ben | 2026-12-02 |")
      people = notes.create(nil, "People", format: "markdown", body: "")
      notes.create(nil, "Person", format: "markdown", body: "Due: {due}")
      run = le_run(notes, LE_TEAM.sub(%("{name}"), %("{nom}")))
      run.run!
      run.status.failed?.should be_true
      failed = run.records.flat_map(&.leaves).find!(&.outcome.failed?)
      failed.reason.should eq("the row has no column nom; its columns are name, due; nothing was made")
      notes.children(people.id).should be_empty
    end
  end
end

private LE_FILE_RECIPE = "Recipe: File the new tasks\n" \
                         "  Schedule: every day at 07:00\n" \
                         "  Tasks of [[Inbox]] with status \"open\" as inbox\n" \
                         "  Tasks of inbox not in [[Filed]] as new\n" \
                         "  File new into [[Today]]"

private LE_FILE_VERB = "Verb: File {task: task} into {dest: note}\n" \
                       "  Doc: Moves one task into a note and logs it in Filed.\n" \
                       "  task: the task to move\n" \
                       "  dest: where it goes\n" \
                       "  Move task to dest\n" \
                       "  Add a row to [[Filed]] from task\n" \
                       "\n" \
                       "Verb: File {items: tasks} into {dest: note}\n" \
                       "  Doc: Files the first task, then goes on with the rest.\n" \
                       "  items: the tasks to file\n" \
                       "  dest: where they go\n" \
                       "  Decompose items as task and others\n" \
                       "  File task into dest\n" \
                       "  File others into dest\n" \
                       "\n" \
                       "Verb: File {items: no tasks} into {dest: note}\n" \
                       "  Doc: Nothing is left to file.\n" \
                       "  items: the empty list\n" \
                       "  dest: where they would have gone"

private def le_offline_setup(db : Burl::Database) : Burl::Note
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home\nCall plumber +home")
  notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
  notes.create(nil, "Filed", format: "markdown", body: "| Task | Date |\n| --- | --- |")
  notes.create(nil, "File", body: LE_FILE_VERB, format: "recipe")
  notes.create(nil, "File the new tasks", body: LE_FILE_RECIPE, format: "recipe")
end

# Runs whatever is due at 09:00 on 2099-01-05 as `device`, after this
# device accepts the recipe.
private def le_run_due(db : Burl::Database, recipe_stable_id : String, device : String) : Array(String)
  notes = Burl::Notes.new(db.db)
  recipe = notes.all.find(&.stable_id.== recipe_stable_id).not_nil!
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes, device)
  acceptance.accept!(recipe.id)
  log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
  Burl::Recipe::Schedule.run_due(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), device).map(&.outcome)
end

private def le_body(db : Burl::Database, title : String) : String
  Burl::Notes.new(db.db).all.find(&.title.== title).not_nil!.body
end

private def le_devices(db : Burl::Database) : Array(String)
  devices = [] of String
  db.db.query("SELECT device FROM recipe_runs ORDER BY device") { |rs| rs.each { devices << rs.read(String) } }
  devices
end

describe "File the new tasks on two copies apart (plan 430, RL8 unit 5, AC 12)" do
  # Predicted, as RL5's AC 4 ends: each copy files both tasks while apart,
  # and shows only its own run; drained both ways, each task is in Today
  # twice and has two rows in Filed, Inbox is empty, and both copies hold
  # both run records.
  it "keeps both copies' runs when they file apart and drain both ways" do
    with_test_db do |home|
      recipe = le_offline_setup(home)
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        le_run_due(copy, recipe.stable_id, "device-b").should eq(["ran"])
        le_devices(copy).should eq(["device-b"])
        copy.save
        copy.close
        le_run_due(home, recipe.stable_id, "device-a").should eq(["ran"])
        le_devices(home).should eq(["device-a"])
        home.save
        home.import_from!(copy_path)
        home.save
        copy = Burl::Database.open(copy_path)
        copy.import_from!(home.path)
        copy.save
        [home, copy].each do |db|
          today = le_body(db, "Today").split('\n')
          today.count("Buy stamps +home").should eq(2)
          today.count("Call plumber +home").should eq(2)
          filed = le_body(db, "Filed").split('\n')
          filed.count(&.starts_with?("| Buy stamps +home |")).should eq(2)
          filed.count(&.starts_with?("| Call plumber +home |")).should eq(2)
          le_body(db, "Inbox").split('\n').reject(&.blank?).should be_empty
          le_devices(db).should eq(["device-a", "device-b"])
        end
        copy.close
      end
    end
  end
end

require "./spec_helper"
require "../src/burl/cli"

# Plan 430 slice 6 (ADR-0061): `recipes due` and `recipes run-due`. Each
# example says what was predicted.

private record CliRun, status : Int32, stdout : String, stderr : String

private def recipes_cli(argv : Array(String)) : CliRun
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, stdout, stderr)
  CliRun.new(status, stdout.to_s, stderr.to_s)
end

private def recipes_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]", format: "recipe")
    notes.create(nil, "Inbox")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
    db.save
    db.close
    yield path
  end
end

describe "burl-backend recipes" do
  # Predicted: `due` lists the occurrence and writes nothing (a second `due`
  # says the same); `run-due` runs and records it, exit 0, and `due` then
  # says nothing is due; a bad clock and an unknown sub-verb are refused.
  it "lists what is due, runs it once and records it" do
    recipes_notebook do |path|
      before = File.read(path)
      due = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"])
      {due.status, due.stdout}.should eq({0, "2099-01-05T07:00  run   late     Tidy\n"})
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.should eq(due.stdout)
      File.read(path).should eq(before)
      ran = recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:12"])
      {ran.status, ran.stdout}.should eq({0, "2099-01-05T07:00  ran      Tidy (1 change)\n"})
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:13"]).stdout.should eq("nothing is due\n")
      recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:13"]).stdout.should eq("nothing is due\n")
      bad = recipes_cli(["recipes", "due", path, "--now=tomorrow"])
      bad.status.should_not eq(0)
      bad.stderr.should contain("--now is written YYYY-MM-DDTHH:MM")
      recipes_cli(["recipes", "tidy", path]).status.should_not eq(0)
    end
  end

  # A recipe with no title is named by where it is, so it can be found.
  it "names a recipe with no title by its path, in what is due and in what waits" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      plans = notes.create(notes.create(nil, "Work").id, "Plans")
      body = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
      recipe = notes.create(plans.id, "", body: body, format: "recipe")
      notes.create(plans.id, "", body: body, format: "recipe")
      notes.create(nil, "Inbox")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id)
      chores = notes.create(nil, "Chores", body: "Do [[it::#{recipe.stable_id}]] due:2099-01-05", format: "todotxt")
      spec_typed!(notes, acceptance, chores.id) # a line a person wrote
      db.save
      db.close
      due = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"])
      due.stdout.should eq("2099-01-05T07:00  run   late     Work > Plans > (untitled)\n" \
                           "2099-01-05T00:00  run    todo.txt  Work > Plans > (untitled)\n" \
                           "Work > Plans > (untitled) is not accepted on this machine. Open it in burl to accept it.\n")
    end
  end

  it "names a recipe with no title by its path in what ran" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      plans = notes.create(notes.create(nil, "Work").id, "Plans")
      recipe = notes.create(plans.id, "", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Inbox")
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
      db.save
      db.close
      ran = recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:12"])
      ran.stdout.should eq("2099-01-05T07:00  ran      Work > Plans > (untitled) (1 change)\n")
    end
  end

  # A title burl cleaned has no control character, so this one is written
  # around it. A step's reason can hold a file's name the same way.
  it "prints a control character in what ran as its escape" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Inbox")
      db.db.exec "UPDATE notes SET title = ? WHERE id = ?", "Ti\edy", recipe.id
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
      db.save
      db.close
      ran = recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:12"])
      ran.stdout.should eq("2099-01-05T07:00  ran      Ti\\edy (1 change)\n")
    end
  end

  # Predicted: a notebook older than this burl's format is refused in one
  # line by both sub-verbs, and left byte-identical.
  it "refuses an older notebook in one line, without upgrading it" do
    recipes_notebook do |path|
      DB.open("sqlite3://#{path}") { |raw| raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}" }
      before = File.read(path)
      {"due", "run-due"}.each do |sub|
        run = recipes_cli(["recipes", sub, path, "--now=2099-01-05T09:12"])
        run.status.should_not eq(0)
        run.stderr.lines.size.should eq(1)
      end
      File.read(path).should eq(before)
    end
  end
end

describe "burl-backend recipes with a todo.txt line" do
  # Predicted: `due` lists the line, `run-due` runs the recipe for the
  # line's date, ticks it and writes the next line, and `due` is then empty.
  it "lists, runs and ticks a due todo.txt line" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Inbox")
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05 rec:1d", format: "todotxt")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id)
      spec_typed!(notes, acceptance, todo.id)
      db.save
      db.close
      due = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"])
      due.stdout.should eq("2099-01-05T00:00  run    todo.txt  Tidy\n")
      ran = recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:12"])
      ran.stdout.should eq("2099-01-05T00:00  ran      Tidy (1 change)\n")
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:13"]).stdout.should eq("nothing is due\n")
      again = Burl::Database.open(path)
      begin
        lines = Burl::Notes.new(again.db).find(todo.id).not_nil!.body.split('\n')
        lines.size.should eq(2)
        lines[0].should start_with("x 2099-01-05 ")
        lines[1].should eq("Run [[Tidy]] due:2099-01-06 rec:1d")
      ensure
        again.close
      end
    end
  end
end

# A recipe that would start by itself, by a schedule or a trigger, and is
# not accepted on this machine never becomes due. `recipes due` names each
# one, so "nothing is due" is said only when no recipe waits for an accept.
private def recipes_waiting(*bodies : {String, String}, accept : String? = nil, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox")
    made = bodies.map { |(title, body)| {title, notes.create(nil, title, body: body, format: "recipe")} }
    made.each { |(title, note)| Burl::Recipe::Acceptance.new(db.db, notes).accept!(note.id) if title == accept }
    db.save
    db.close
    yield path
  end
end

private RECIPES_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private RECIPES_TRIGGERED = "Recipe: r\n  Trigger: the notes under [[Inbox]] change\n  Archive [[Inbox]]"
private RECIPES_BY_HAND   = "Recipe: r\n  Archive [[Inbox]]"
private RECIPES_ASK       = " is not accepted on this machine. Open it in burl to accept it.\n"

describe "burl-backend recipes due, for a recipe that is not accepted on this machine" do
  it "names a recipe with a schedule and one with a trigger, and writes nothing" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}, {"Watch", RECIPES_TRIGGERED}) do |path|
      before = File.read(path)
      due = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"])
      {due.status, due.stdout}.should eq({0, "Tidy#{RECIPES_ASK}Watch#{RECIPES_ASK}"})
      File.read(path).should eq(before)
    end
  end

  it "does not name a recipe that only runs by hand, and then nothing is due" do
    recipes_waiting({"Tidy", RECIPES_BY_HAND}) do |path|
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.should eq("nothing is due\n")
    end
  end

  it "names it under what is due, and no longer once it is accepted" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}, {"Sweep", RECIPES_SCHEDULED}, accept: "Tidy") do |path|
      due = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"])
      due.stdout.should eq("2099-01-05T07:00  run   late     Tidy\nSweep#{RECIPES_ASK}")
    end
  end

  it "does not name one in Archive" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}) do |path|
      db = Burl::Database.open(path)
      notes = Burl::Notes.new(db.db)
      Burl::Archive.archive!(notes, notes.all.find!(&.title.==("Tidy")).id)
      db.save
      db.close
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.should eq("nothing is due\n")
    end
  end

  it "leaves run-due as it was: it runs nothing for it and says nothing is due" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}) do |path|
      before = File.read(path)
      recipes_cli(["recipes", "run-due", path, "--now=2099-01-05T09:12"]).stdout.should eq("nothing is due\n")
      File.read(path).should eq(before)
    end
  end

  it "prints a title with control and format characters as spaces, in burl's own sentence" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}) do |path|
      db = Burl::Database.open(path)
      db.db.exec "UPDATE notes SET title = ? WHERE title = 'Tidy'", "Ti\e[2Jdy\u202Eup"
      db.save
      db.close
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.should eq("Ti [2Jdy up#{RECIPES_ASK}")
    end
  end

  it "names twenty and counts the rest" do
    recipes_waiting({"Tidy 01", RECIPES_SCHEDULED}) do |path|
      db = Burl::Database.open(path)
      notes = Burl::Notes.new(db.db)
      (2..23).each { |i| notes.create(nil, "Tidy #{i.to_s.rjust(2, '0')}", body: RECIPES_SCHEDULED, format: "recipe") }
      db.save
      db.close
      lines = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.lines
      lines.size.should eq(21)
      lines.first(20).should eq((1..20).map { |i| "Tidy #{i.to_s.rjust(2, '0')}#{RECIPES_ASK.chomp}" })
      lines.last.should eq("and 3 more are not accepted on this machine.")
    end
  end

  it "says no more when exactly twenty wait" do
    recipes_waiting({"Tidy", RECIPES_SCHEDULED}) do |path|
      db = Burl::Database.open(path)
      notes = Burl::Notes.new(db.db)
      19.times { |i| notes.create(nil, "More #{i}", body: RECIPES_SCHEDULED, format: "recipe") }
      db.save
      db.close
      lines = recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.lines
      lines.size.should eq(20)
      lines.all?(&.ends_with?(RECIPES_ASK.chomp)).should be_true
    end
  end

  it "cuts a title longer than eighty characters" do
    recipes_waiting({"T" * 100, RECIPES_SCHEDULED}) do |path|
      recipes_cli(["recipes", "due", path, "--now=2099-01-05T09:12"]).stdout.should eq("#{"T" * 77}...#{RECIPES_ASK}")
    end
  end
end

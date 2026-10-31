require "./spec_helper"
require "../src/burl/cli"

# `burl-backend fork` (plan 412, F1). The AC: the command line writes a
# fork holding the same notes the dialog does with the same choices, so
# each example compares the file the verb wrote against `Fork.choose`.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(*argv : String) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv.to_a, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

private def reading(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

private def titles(path : String) : Array(String)
  reading(path) { |db| Burl::Notes.new(db.db).all.map(&.title).sort }
end

# Home at rest, as a CLI always finds it: Plan > Child > Grandchild,
# Plan links to Roadmap, Handoffs links to Plan.
private def with_home_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    plan = notes.create(nil, "Plan", body: "see [[Roadmap]]")
    child = notes.create(plan.id, "Child")
    notes.create(child.id, "Grandchild")
    notes.create(nil, "Roadmap")
    notes.create(nil, "Handoffs", body: "see [[Plan]]")
    plan_sid = plan.stable_id
    db.save
    db.close
    with_scratch_path do |destination|
      yield path, plan_sid, destination
    end
  end
end

# What the dialog would carry with the same choices, by title, plus the
# folder when anything is linked.
private def dialog_titles(path : String, sid : String, choices : Burl::Fork::Choices) : Array(String)
  reading(path) do |db|
    id = Burl::Notes.new(db.db).resolve_stable_id(sid).not_nil!
    selection = Burl::Fork.choose(db, id, choices)
    names = selection.notes.map(&.title)
    names << Burl::Fork::LINKED_FOLDER unless selection.linked.empty?
    names.sort
  end
end

describe "burl-backend fork" do
  it "writes the same notes the dialog would, and reports them" do
    with_home_file do |path, sid, destination|
      run = cli("fork", path, sid, destination)
      run.stderr.should eq("")
      run.status.should eq(Burl::CLI::OK)
      reported = JSON.parse(run.stdout)
      reported["fork"].as_s.should eq(destination)
      reported["notes"].as_i.should eq(4)
      reported["bytes"].as_i64.should eq(File.size(destination))
      titles(destination).should eq(dialog_titles(path, sid, Burl::Fork::Choices.new))
      titles(destination).should eq(["Child", "Grandchild", "Linked from home", "Plan", "Roadmap"])
    end
  end

  it "takes each box as a flag" do
    with_home_file do |path, sid, destination|
      run = cli("fork", path, sid, destination, "--depth=1", "--links-out=false", "--backlinks=true")
      run.status.should eq(Burl::CLI::OK)
      choices = Burl::Fork::Choices.new(depth: 1, links_out: false, backlinks: true)
      titles(destination).should eq(dialog_titles(path, sid, choices))
      titles(destination).should eq(["Child", "Handoffs", "Linked from home", "Plan"])
    end
  end

  it "records the fork in PATH" do
    with_home_file do |path, sid, destination|
      copy_id = JSON.parse(cli("fork", path, sid, destination).stdout)["copy_id"].as_s
      reading(path) do |db|
        db.merkle.root_hash_named("fork:#{copy_id}").should_not be_nil
      end
    end
  end

  it "refuses --depth with --children=false, and writes nothing" do
    with_home_file do |path, sid, destination|
      run = cli("fork", path, sid, destination, "--children=false", "--depth=2")
      run.status.should eq(Burl::CLI::REFUSED)
      run.stderr.should contain("--depth counts levels of children")
      File.exists?(destination).should be_false
    end
  end

  it "refuses an existing destination with exit 1" do
    with_home_file do |path, sid, destination|
      File.write(destination, "occupied")
      run = cli("fork", path, sid, destination)
      run.status.should eq(Burl::CLI::REFUSED)
      run.stderr.should contain("already exists")
      File.read(destination).should eq("occupied")
    end
  end
end

describe "burl-backend merge, on a fork" do
  # The man page says a fork "can be imported back with merge". F2
  # builds the import's own surface; this is the verb that exists now.
  it "takes the fork's edit and leaves every note it did not carry" do
    with_home_file do |path, sid, destination|
      cli("fork", path, sid, destination).status.should eq(Burl::CLI::OK)
      fork = Burl::Database.open(destination)
      begin
        child = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Child" }
        Burl::Notes.new(fork.db).rename(child.id, "Child, renamed in the fork")
      ensure
        fork.save
        fork.close
      end
      run = cli("merge", path, destination)
      run.stderr.should eq("")
      run.status.should eq(Burl::CLI::OK)
      titles(path).should eq(["Child, renamed in the fork", "Grandchild", "Handoffs", "Plan", "Roadmap"])
    end
  end
end

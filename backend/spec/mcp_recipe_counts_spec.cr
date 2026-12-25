require "./spec_helper"
require "./support/recipe_wire"

# `--count-recipes` (note 2960, Part 2): burl-mcp counts which kinds of
# steps sent recipes use. Never what they say.

private alias Counts = Burl::Recipe::Counts

# A tools table that counts, on a state folder of its own.
private record Counted, db : Burl::Database, notes : Burl::Notes, tools : Burl::MCP::Tools, state : String do
  def rows : Hash(String, Counts::Row)
    Counts.new.read(db.notebook_id).rows
  end

  def run(recipe : String, preview : Bool = false, base : JSON::Any? = nil) : WireAnswer
    answer = wire_run(tools, recipe, preview, base)
    tools.count_now
    answer
  end

  def wholes : Array(Counts::Row)
    rows.select { |k, _| k.starts_with?("whole: ") }.values
  end

  def file : String
    File.join(state, "burl", "recipe-counts", "#{db.notebook_id}.json")
  end

  # Another burl-mcp on the same notebook.
  def another : Counted
    copy_with(tools: Burl::MCP::Tools.new(notes, db, recipes: true,
      counting: Burl::MCP::RecipeCounting.new(db)))
  end
end

private def with_counted(&)
  state = File.tempname("counted-state")
  Dir.mkdir_p(state)
  ENV["XDG_STATE_HOME"] = state
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db, recipes: true, counting: Burl::MCP::RecipeCounting.new(db))
      yield Counted.new(db, notes, tools, state)
    end
  ensure
    FileUtils.rm_rf(state)
  end
end

# Whether the counts file stood when each answer was written.
private class Probe < IO
  getter stood = [] of Bool

  def initialize(@file : String)
  end

  def read(slice : Bytes) : Int32
    raise IO::Error.new("an output")
  end

  def write(slice : Bytes) : Nil
    @stood << File.exists?(@file)
  end
end

private def add_step(text : String = "a") : String
  %(Add text "#{text}" to [[Log]])
end

describe "burl-mcp --count-recipes" do
  it "is its own flag, passed on to the build that takes the session over" do
    Burl::MCP::RecipeFlag.split_counting(["a.burl", "--count-recipes"]).should eq({true, ["a.burl"]})
    Burl::MCP::RecipeFlag.split_counting(["a.burl"]).should eq({false, ["a.burl"]})
    Burl::MCP.exec_args("/n/a.burl", nil, [] of String, recipes: true, count_recipes: true)
      .should eq(["/n/a.burl", "--recipes", "--count-recipes"])
    Burl::MCP.exec_args("/n/a.burl", nil, [] of String, recipes: true).should eq(["/n/a.burl", "--recipes"])
  end

  it "makes no file and no folder when it is off" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      off = wire_tools(c.notes, c.db)
      wire_run(off, wire_recipe(add_step)).status.should eq("ran")
      off.count_now
      Dir.exists?(File.join(c.state, "burl", "recipe-counts")).should be_false
    end
  end

  it "counts the whole and each run of neighbors, and runs and sessions apart" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      recipe = wire_recipe(add_step("a"), add_step("b"), add_step("c"))
      c.run(recipe).status.should eq("ran")
      c.rows.size.should eq(3) # the whole, the pair and the three
      c.run(recipe)
      c.rows.values.map { |r| {r.runs, r.sessions} }.uniq!.should eq([{2, 1}])
      c.another.run(recipe)
      c.rows.values.map { |r| {r.runs, r.sessions} }.uniq!.should eq([{3, 2}])
    end
  end

  it "counts a preview, and a run that needed a base, apart from a real run" do
    with_counted do |c|
      c.notes.create(nil, "Plan", "Status: open")
      change = wire_recipe(%(Replace line like "Status: *" in [[Plan]] with "Status: done"))
      c.run(change, preview: true).status.should eq("preview")
      answer = c.run(change)
      answer.status.should eq("needs_base")
      c.wholes.map { |r| {r.runs, r.previews} }.should eq([{0, 2}])
      c.run(change, base: answer["base"]).status.should eq("ran")
      c.wholes.map { |r| {r.runs, r.previews} }.should eq([{1, 2}])
    end
  end

  it "counts a failed run against the runs of steps that hold the failed line" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      c.run(wire_recipe(add_step, add_step, %(Replace line like "zzz" in [[Log]] with "y"))).status.should eq("failed")
      c.wholes.map { |r| {r.runs, r.failed} }.should eq([{1, 1}])
      pairs = c.rows.select { |k, _| !k.starts_with?("whole: ") && k.split(" > ").size == 2 }
      pairs.values.map { |r| {r.runs, r.failed} }.sort!.should eq([{1, 0}, {1, 1}])
    end
  end

  it "counts a marked recipe as marked, not as a run, with ? for the step" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      c.run(wire_recipe(add_step, "Frobnicate the log")).status.should eq("marked")
      c.rows.keys.all?(&.ends_with?(" > ?")).should be_true
      c.rows.values.map { |r| {r.marked, r.runs} }.uniq!.should eq([{1, 0}])
    end
  end

  it "counts a run that is taken back, and not one that cannot be" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      run = c.run(wire_recipe(add_step))["run"].as_s
      c.tools.call("burl_recipe_undo", JSON::Any.new({"run" => JSON::Any.new(run)}))
      c.tools.count_now
      c.wholes.map { |r| {r.runs, r.undone} }.should eq([{1, 1}])
      expect_raises(Burl::MCP::Tools::ToolFailure) do
        c.tools.call("burl_recipe_undo", JSON::Any.new({"run" => JSON::Any.new(run)}))
      end
      c.tools.count_now
      c.wholes.map(&.undone).should eq([1])
    end
  end

  it "calls a notebook's own verb \"a verb\"" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      c.notes.create(nil, "Tidy", "Verb: Tidy {n: note}\n  Doc: d\n  n: n\n  Add text \"t\" to n", format: "recipe")
      c.run(wire_recipe("Tidy [[Log]]", add_step)).status.should eq("ran")
      c.rows.keys.any?(&.starts_with?("whole: a verb > ")).should be_true
      c.rows.keys.join.should_not contain("Tidy")
    end
  end

  # security-coordinator's spec: one odd word in everything a recipe can say.
  it "writes no title, line, link, number, verb name or bound name anywhere in the state folder" do
    with_counted do |c|
      log = c.notes.create(nil, "Zyzzogeton log", "- [ ] zyzzogeton 7351977 +zyzzogeton")
      c.notes.create(nil, "Zyzzogeton verb",
        "Verb: Zyzzogeton {zyzzogeton: note}\n  Doc: zyzzogeton\n  zyzzogeton: zyzzogeton\n  " \
        "Add text \"zyzzogeton\" to zyzzogeton", format: "recipe")
      link = "[[Zyzzogeton log]]"
      steps = [
        "Zyzzogeton #{link}",
        %(Tasks of #{link} matching "+zyzzogeton" as zyzzogeton),
        %(Add text "zyzzogeton 7351977" to #{link}),
      ]
      recipe = "Recipe: zyzzogeton\n" + steps.map { |s| "  #{s}" }.join('\n')
      c.run(recipe, preview: true).status.should eq("preview")
      ran = c.run(recipe, base: wire_base(c.tools, log.id))
      ran.status.should eq("ran")
      c.tools.call("burl_recipe_undo", JSON::Any.new({"run" => JSON::Any.new(ran["run"].as_s)}))
      c.tools.count_now
      c.run(wire_recipe(%(Add text "z" to line like "zyzzogeton" in #{link}),
        %(Add text "z" to line like "zz7351977" in #{link}))).status.should eq("failed")
      c.run(wire_recipe("Zyzzogeton the 7351977")).status.should eq("marked")

      # The control: the counts went up.
      c.rows.values.sum(&.runs).should be > 0
      c.rows.values.sum(&.marked).should be > 0
      c.rows.values.sum(&.failed).should be > 0
      c.rows.values.sum(&.previews).should be > 0
      c.rows.values.sum(&.undone).should be > 0

      files = Dir.glob("#{c.state}/**/*", match: File::MatchOptions::DotFiles).select { |f| File.file?(f) }
      files.should_not be_empty
      files.each do |file|
        said = "#{file}\n#{File.read(file)}".downcase
        said.should_not contain("zyzzogeton")
        said.should_not contain("7351977")
      end
    end
  end

  it "sends the answer before it touches the file" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      call = {"jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => {
        "name" => "burl_recipe_run", "arguments" => {"recipe" => wire_recipe(add_step)},
      }}.to_json
      probe = Probe.new(c.file)
      protocol = Burl::MCP::Protocol.new(c.tools, server_version: "t")
      Burl::MCP::Server.new(protocol, IO::Memory.new("#{call}\n"), probe).run
      probe.stood.should_not be_empty
      probe.stood.uniq.should eq([false])
      File.exists?(c.file).should be_true
    end
  end

  it "runs as ever and says nothing of it when the counts cannot be written" do
    with_counted do |c|
      c.notes.create(nil, "Log")
      Dir.mkdir_p(File.join(c.state, "burl"))
      File.write(File.join(c.state, "burl", "recipe-counts"), "in the way")
      answer = c.run(wire_recipe(add_step))
      answer.status.should eq("ran")
      answer.json.to_json.should_not contain("count")
    end
  end
end

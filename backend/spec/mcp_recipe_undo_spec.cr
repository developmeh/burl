require "./spec_helper"
require "./support/recipe_wire"

# `burl_recipe_undo` (note 2955, slice 2): takes back one run of this
# session, all of it or nothing.
private def undo(tools : Burl::MCP::Tools, run : String) : {Bool, String}
  {false, tools.call("burl_recipe_undo", JSON::Any.new({"run" => JSON::Any.new(run)}))}
rescue ex : Burl::MCP::Tools::ToolFailure
  {true, ex.message.not_nil!}
end

private def bodies(notes : Burl::Notes) : Array({String, String})
  # The Deleted section a first Delete makes stays, as after the tool.
  notes.children(nil).reject(&.title.== "Deleted").map { |note| {note.title, note.body} }.sort!
end

private def add(tools : Burl::MCP::Tools, text : String) : WireAnswer
  wire_run(tools, wire_recipe(%(Add text "#{text}" to [[Log]])))
end

describe "burl_recipe_undo" do
  it "takes back a run of every kind of write, and says it did" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log", "- [ ] a")
      notes.create(nil, "Old", "kept")
      before = bodies(notes)
      id = notes.children(nil).find!(&.title.== "Log").id
      old = notes.children(nil).find!(&.title.== "Old").id
      recipe = wire_recipe(%(Tasks of [[Log]] as t), %(Set status of t to "done"),
        %(Make markdown note "New" under [[Log]]), "Delete [[Old]]")
      answer = wire_run(tools, recipe, base: wire_base(tools, id, old))
      answer.status.should eq("ran")
      answer["undo"].as_bool.should be_true
      error, said = undo(tools, answer["run"].as_s)
      error.should be_false
      JSON.parse(said)["status"].should eq("undone")
      bodies(notes).should eq(before)
    end
  end

  it "gives no id to a preview, a failed run or a run that wrote nothing" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log", "- [ ] a")
      wire_run(tools, wire_recipe(%(Add text "x" to [[Log]])), preview: true)["run"]?.should be_nil
      wire_run(tools, wire_recipe(%(Add text "x" to line like "zzz" in [[Log]])))["run"]?.should be_nil
      wire_run(tools, wire_recipe("Tasks of [[Log]] as t"))["run"]?.should be_nil
    end
  end

  it "takes back nothing when a note the run wrote has changed since" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log")
      run = add(tools, "x")["run"].as_s
      add(tools, "later")
      after = bodies(notes)
      error, said = undo(tools, run)
      error.should be_true
      said.should contain("Log")
      bodies(notes).should eq(after)
    end
  end

  it "takes back nothing from a note a person has archived since" do
    with_wire do |_, notes, tools|
      log = notes.create(nil, "Log")
      run = add(tools, "x")["run"].as_s
      tools.call("burl_note_archive", JSON.parse(%({"id":#{log.id}})))
      error, said = undo(tools, run)
      error.should be_true
      said.should contain("archived")
    end
  end

  # The run archived it, and a person has put it away again since.
  {
    "deleted it"                            => ->(notes : Burl::Notes, id : Int64) { Burl::Deleted.trash!(notes, id); nil },
    "brought it back and archived it again" => ->(notes : Burl::Notes, id : Int64) {
      sleep 5.milliseconds
      notes.set_archived(id, false)
      sleep 5.milliseconds
      notes.set_archived(id, true)
    },
  }.each do |what, person|
    it "takes back nothing where the run archived a note and a person #{what} since" do
      with_wire do |_, notes, tools|
        log = notes.create(nil, "Log")
        run = wire_run(tools, wire_recipe("Archive [[Log]]"))["run"].as_s
        person.call(notes, log.id)
        undo(tools, run)[0].should be_true
        notes.find(log.id).not_nil!.read_only?.should be_true
      end
    end
  end

  it "takes back an Archive of its own" do
    with_wire do |_, notes, tools|
      log = notes.create(nil, "Log")
      run = wire_run(tools, wire_recipe("Archive [[Log]]"))["run"].as_s
      undo(tools, run)[0].should be_false
      notes.find(log.id).not_nil!.archived?.should be_false
    end
  end

  it "says in the answer of a run too big to keep that it cannot be taken back" do
    with_wire do |db, notes, _|
      notes.create(nil, "Log")
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(kept_bytes: 10))
      answer = add(tools, "x")
      answer["undo"].as_bool.should be_false
      answer["run"]?.should be_nil
      answer["undo_why"].as_s.should contain("cannot be taken back")
    end
  end

  it "keeps a run whose record is exactly as big as allowed, and not one byte more" do
    steps = [] of Burl::MCP::RecipeRuns::Step
    left = [] of Burl::MCP::RecipeRuns::Left
    roomy = Burl::MCP::RecipeRuns.new(20, 1_000)
    roomy.keep(steps, left).should_not be_nil
    size = roomy.all.first.to_json.bytesize
    Burl::MCP::RecipeRuns.new(20, size).keep(steps, left).should_not be_nil
    Burl::MCP::RecipeRuns.new(20, size - 1).keep(steps, left).should be_nil
  end

  it "still takes a run back after a newer build has taken the session over" do
    with_wire do |db, notes, tools|
      notes.create(nil, "Log")
      run = add(tools, "x")["run"].as_s
      carry = Burl::MCP::Carry.new("1.0.0", "launch_path", nil, nil, [] of Burl::MCP::Carry::Ask, false, nil,
        Bytes.empty, tools.recipe_runs.all)
      successor = wire_tools(notes, db)
      successor.recipe_runs.restore(Burl::MCP::Carry.from_json(carry.to_json).runs)
      undo(successor, run)[0].should be_false
      wire_body(notes, notes.children(nil).find!(&.title.== "Log").id).should eq("")
    end
  end

  it "takes a run back once" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log")
      run = add(tools, "x")["run"].as_s
      undo(tools, run)[0].should be_false
      undo(tools, run)[0].should be_true
    end
  end

  it "keeps the last 20 runs of the session" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log")
      ids = Array.new(21) { |i| add(tools, "x#{i}")["run"].as_s }
      ids.uniq.size.should eq(21)
      undo(tools, ids.first)[1].should contain("no run #{ids.first}")
      undo(tools, ids.last)[0].should be_false
    end
  end

  it "knows no run of another session" do
    with_wire do |db, notes, tools|
      notes.create(nil, "Log")
      run = add(tools, "x")["run"].as_s
      undo(wire_tools(notes, db), run)[0].should be_true
    end
  end

  it "says on the step that Archive cannot be fully taken back" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Log")
      answer = wire_run(tools, wire_recipe("Archive [[Log]]"))
      answer["steps"][0]["undo"].as_s.should contain("history")
    end
  end

  it "is not offered without --recipes" do
    with_wire do |db, notes, _|
      tools = Burl::MCP::Tools.new(notes, db)
      expect_raises(Exception) { tools.call("burl_recipe_undo", JSON.parse(%({"run":"r1"}))) }
    end
  end
end

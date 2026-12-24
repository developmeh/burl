require "./spec_helper"
require "./support/recipe_wire"

# Note 2963: what an agent is told of narrowing a list. The forms are the
# grammar's own (`BurlRecipe::TaskSets`), not a second list.

private def listed(tools : Burl::MCP::Tools, query : String) : Array(JSON::Any)
  JSON.parse(tools.call("burl_recipe_steps", JSON::Any.new({"query" => JSON::Any.new(query)})))["steps"].as_a
end

private def forms(filters) : Array(String)
  filters.flat_map { |one| one.map(&.[0]) }
end

private def instructions(tools : Burl::MCP::Tools) : String
  protocol = Burl::MCP::Protocol.new(tools, server_version: "t")
  answer = protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})).not_nil!
  JSON.parse(answer)["result"]["instructions"].as_s
end

describe "burl_recipe_steps, a step that reads a list" do
  {"Tasks of {x: note}" => BurlRecipe::TaskSets::FILTERS,
   "Notes of {x: note}" => BurlRecipe::TaskSets::NOTE_FILTERS}.each do |pattern, filters|
    it "says how #{pattern} narrows, in the grammar's own words" do
      with_wire do |_, _, tools|
        step = listed(tools, pattern[0, pattern.index!('{') - 1]).find! { |s| s["pattern"] == pattern }
        whole = pattern.starts_with?("Notes") ? "; `title like` and `title matching` take the whole title" : ""
        step["narrows"].should eq(forms(filters).join(", ") + "; each once, more after `and`" + whole)
      end
    end
  end

  it "says nothing of narrowing on a step that takes no filter" do
    with_wire do |_, _, tools|
      found = listed(tools, "move")
      found.should_not be_empty
      # But for those that make its lists, which are told beside it.
      found.reject(&.["does"].as_s.includes?("as found")).count(&.["narrows"]?).should eq(0)
    end
  end
end

describe "the recipe paragraph of the instructions" do
  # What it shows runs as written.
  it "shows one example of a job a recipe does better, and it lints" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Inbox", "call Ana +office", format: "todotxt")
      told = instructions(tools)
      steps = told.lines.map(&.strip).select { |l| l.starts_with?("Tasks of [[Inbox]]") || l.starts_with?("Set due of ") }
      steps.size.should eq(2)
      steps[0].should contain(%(and project "office"))
      wire_run(tools, wire_recipe(steps[0], steps[1]), preview: true).status.should eq("preview")
    end
  end
end

require "./spec_helper"
require "./support/recipe_wire"

# `burl_recipe_steps` (note 2955, slice 2): every step a sent recipe may
# use, from the list the app's step picker reads, and this notebook's verbs.
private def steps(tools : Burl::MCP::Tools, query : String) : Array(JSON::Any)
  JSON.parse(tools.call("burl_recipe_steps", JSON::Any.new({"query" => JSON::Any.new(query)})))["steps"].as_a
end

private def patterns(found : Array(JSON::Any)) : Array(String)
  found.map(&.["pattern"].as_s)
end

describe "burl_recipe_steps" do
  it "lists every built-in step a sent recipe may use, and no other" do
    with_wire do |_, _, tools|
      found = patterns(steps(tools, ""))
      Burl::Verbs::REGISTRY.map(&.verb_spec).each do |spec|
        found.includes?(spec.pattern).should eq(spec.recipe && spec.sent) if spec.recipe
      end
    end
  end

  it "says what each does and what it writes" do
    with_wire do |_, _, tools|
      found = steps(tools, "add text")
      found.should_not be_empty
      found.each do |step|
        step["does"].as_s.should_not be_empty
        step["writes"].as_s.should_not be_empty
      end
    end
  end

  it "lists this notebook's verbs as the notebook's own, by pattern and one line" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Tidy", "Verb: Tidy {folder: note}\n  Doc: Puts a folder away.\n" \
                                "  folder: the folder\n  Archive folder", format: "recipe")
      found = steps(tools, "tidy")
      patterns(found).should eq(["Tidy {folder: note}"])
      found[0]["source"].as_s.should eq("notebook")
      found[0]["does"].as_s.should_not contain("\n")
    end
  end

  it "is not offered without --recipes" do
    with_wire do |db, notes, _|
      tools = Burl::MCP::Tools.new(notes, db)
      expect_raises(Exception) { tools.call("burl_recipe_steps", JSON.parse(%({"query":""}))) }
    end
  end
end

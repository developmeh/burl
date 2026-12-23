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
  # One pattern a verb, as the picker shows it; a verb's other wordings are
  # the `nearest` of a mark.
  it "lists every verb a sent recipe may use, and no other" do
    with_wire do |_, _, tools|
      found = patterns(steps(tools, "")).to_set
      specs = Burl::Verbs::REGISTRY.map(&.verb_spec)
      offered = specs.select { |spec| spec.recipe && spec.sent }
      missing = offered.group_by(&.name).reject { |_, ways| ways.any? { |way| found.includes?(way.pattern) } }
      missing.keys.should eq([] of String)
      specs.reject(&.sent).each { |spec| found.includes?(spec.pattern).should be_false }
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

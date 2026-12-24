require "./spec_helper"
require "./support/recipe_wire"

# `burl_recipe_steps` (note 2955, slice 2): every step a sent recipe may
# use, from the list the app's step picker reads, and this notebook's verbs.
# A step is told in full or by its pattern alone, so the answer stays small
# (note 2963: the whole list was 19 KB, about 7,700 tokens).
private def answer(tools : Burl::MCP::Tools, query : String) : String
  tools.call("burl_recipe_steps", JSON::Any.new({"query" => JSON::Any.new(query)}))
end

private def steps(tools : Burl::MCP::Tools, query : String) : Array(JSON::Any)
  JSON.parse(answer(tools, query))["steps"].as_a
end

private def bare(tools : Burl::MCP::Tools, query : String, key = "patterns") : Array(String)
  JSON.parse(answer(tools, query))[key]?.try(&.as_a.map(&.as_s)) || [] of String
end

# The steps added beside those the query found, to make their lists.
private def makers(tools : Burl::MCP::Tools, query : String) : Array(JSON::Any)
  steps(tools, query).select(&.["does"].as_s.includes?("as found"))
end

# Every pattern one answer names, in full or not.
private def patterns(tools : Burl::MCP::Tools, query : String) : Array(String)
  steps(tools, query).map(&.["pattern"].as_s) + bare(tools, query) + bare(tools, query, "notebook_patterns")
end

private TIDY = "Verb: Tidy {folder: note}\n  Doc: Puts a folder away.\n" \
               "  folder: the folder\n  Archive folder"

describe "burl_recipe_steps" do
  it "lists every verb a sent recipe may use, each on its own, and no other" do
    with_wire do |_, _, tools|
      found = patterns(tools, "")
      specs = Burl::Verbs::REGISTRY.map(&.verb_spec)
      specs.select(&.recipe).each { |spec| found.includes?(spec.pattern).should eq(spec.sent) }
    end
  end

  it "without a query gives each step's pattern only, and says how to get the rest" do
    with_wire do |_, _, tools|
      steps(tools, "").should be_empty
      bare(tools, "").size.should be > 50
      JSON.parse(answer(tools, ""))["how"].as_s.should contain("words of its pattern")
    end
  end

  # About 2.7 bytes a token, as measured (note 2963).
  it "answers the empty query in about 1,500 tokens" do
    with_wire do |_, _, tools|
      answer(tools, "").bytesize.should be <= 4_000
    end
  end

  {"move", "move note", "task", "table", "add text", "notes of", "tasks of"}.each do |query|
    it "answers #{query.inspect} in about 700 tokens, one step of it in full at least" do
      with_wire do |_, _, tools|
        # The steps that make lists come on top (note 2963): without them
        # the step the query names was pushed out.
        beside = makers(tools, query).sum(&.to_json.bytesize)
        (answer(tools, query).bytesize - beside).should be <= 2_000
        answer(tools, query).bytesize.should be <= 3_000
        steps(tools, query).should_not be_empty
      end
    end
  end

  it "tells the step a query names in full, ahead of the others" do
    with_wire do |_, _, tools|
      steps(tools, "task").map(&.["pattern"].as_s).should contain("Tasks of {x: note}")
      steps(tools, "move").map(&.["pattern"].as_s).should contain("Move {x: note} under {parent: note}")
    end
  end

  # An agent asking for "table" made no row of its own values: nothing it
  # was shown said that `Declare` does (note 2963, finding 4).
  {"table", "row", "add a row"}.each do |query|
    it "tells how to make a row of given values when asked for #{query.inspect}" do
      with_wire do |_, _, tools|
        declare = steps(tools, query).find! { |s| s["pattern"] == "Declare {v: text}" }
        declare["does"].as_s.should contain("Add a row")
        patterns(tools, query).count("Declare {v: text}").should eq(1)
      end
    end
  end

  # An agent asking for "move" saw steps that take a list and none that
  # makes one, and wrote a step there is not (note 2963, round three).
  {"move", "move note"}.each do |query|
    it "shows the steps that make the lists that #{query.inspect}'s steps take" do
      with_wire do |_, _, tools|
        {"Notes of {x: note}", "Tasks of {x: note}"}.each do |pattern|
          maker = steps(tools, query).find! { |s| s["pattern"] == pattern }
          maker["does"].as_s.should contain("as found")
          maker["narrows"].as_s.should contain("title matching") if pattern.starts_with?("Notes")
          patterns(tools, query).count(pattern).should eq(1)
        end
        steps(tools, query).map(&.["pattern"].as_s).should contain("Move {x: note} under {parent: note}")
      end
    end
  end

  it "says how to ask when nothing matches, with an example" do
    with_wire do |_, _, tools|
      told = JSON.parse(answer(tools, "zebra quilt"))
      told["steps"].as_a.should be_empty
      told["how"].as_s.should contain("`move`")
    end
  end

  it "names each match once, in full or by its pattern" do
    with_wire do |_, _, tools|
      found = patterns(tools, "move")
      found.should eq(found.uniq)
      found.should contain("Move {t: task} to {n: note}")
    end
  end

  it "says what each does and what it writes" do
    with_wire do |_, _, tools|
      found = steps(tools, "add text")
      found.should_not be_empty
      found.each do |step|
        step["does"].as_s.should_not be_empty
        # One added to make another's input writes nothing and says so by
        # saying nothing.
        next if step["does"].as_s.includes?("as found") || step["pattern"] == "Declare {v: text}"
        step["writes"].as_s.should_not be_empty
      end
    end
  end

  it "lists this notebook's verbs as the notebook's own, by pattern and one line" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Tidy", TIDY, format: "recipe")
      bare(tools, "", "notebook_patterns").should eq(["Tidy {folder: note}"])
      bare(tools, "").should_not contain("Tidy {folder: note}")
      found = steps(tools, "tidy")
      found.map(&.["pattern"].as_s).should eq(["Tidy {folder: note}"])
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

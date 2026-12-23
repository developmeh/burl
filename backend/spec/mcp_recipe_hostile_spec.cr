require "./spec_helper"
require "./support/recipe_wire"

# What an agent could send to make the server grow or stall (burl-coordinator,
# 2026-12-23, after a walk without end took 46 GB on the desk). Each must
# answer, and soon. The time is far above what any of these takes and far
# below a runaway.
private HOSTILE_TIME = 20.seconds

private def hostile(tools : Burl::MCP::Tools, recipe : String) : WireAnswer | String
  began = Time.instant
  answer = begin
    wire_run(tools, recipe)
  rescue ex : JSON::ParseException
    fail "no answer: #{ex.message}"
  rescue ex : Burl::MCP::Tools::ToolFailure
    ex.message.not_nil!
  end
  (Time.instant - began).should be < HOSTILE_TIME
  answer
end

# An answer that is a sentence, not JSON.
private def refused(tools : Burl::MCP::Tools, recipe : String) : String?
  tools.call("burl_recipe_run", JSON::Any.new({"recipe" => JSON::Any.new(recipe)}))
  nil
rescue ex : Burl::MCP::Tools::ToolFailure
  ex.message
end

private LOOK = "Verb: Look each of {t: task}\n  Doc: d\n  t: the task\n  Tasks of [[In]] as same\n\n" \
               "Verb: Look each of {ts: tasks}\n  Doc: d\n  ts: the tasks\n  Decompose ts as t and others\n" \
               "  Look each of t\n  Look each of others\n\n" \
               "Verb: Look each of {ts: no tasks}\n  Doc: d\n  ts: the tasks"

private def hostile_notes(notes : Burl::Notes, tasks : Int32 = 3) : Nil
  notes.create(nil, "In", Array.new(tasks) { |i| "- [ ] t#{i}" }.join('\n'))
  notes.create(nil, "Log")
end

describe "a sent recipe made to run away" do
  # Red when the walk goes into the call on the rest: it then reaches its
  # ceiling and says the recipe writes.
  it "walks a list that only reads and finds that it writes nothing" do
    with_wire do |_, notes, _|
      hostile_notes(notes)
      notes.create(nil, "Look", LOOK, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      recipe = wire_recipe("Tasks of [[In]] as t", "Look each of t")
      steps = Burl::Recipe::Run.plan(recipe, Burl::Recipe::FORMAT, vocabulary, nil)
      steps.should be_a(Array(Burl::Recipe::Run::Step))
      Burl::MCP::SentRecipe.writes?(steps.as(Array(Burl::Recipe::Run::Step))).should be_false
    end
  end

  it "answers a list inside a list" do
    with_wire do |_, notes, tools|
      hostile_notes(notes, 300)
      notes.create(nil, "Look", LOOK + "\n\nVerb: Nest each of {t: task}\n  Doc: d\n  t: the task\n" \
                                       "  Tasks of [[In]] as all\n  Look each of all\n\n" \
                                       "Verb: Nest each of {ts: tasks}\n  Doc: d\n  ts: the tasks\n" \
                                       "  Decompose ts as t and others\n  Nest each of t\n  Nest each of others\n\n" \
                                       "Verb: Nest each of {ts: no tasks}\n  Doc: d\n  ts: the tasks", format: "recipe")
      hostile(tools, wire_recipe("Tasks of [[In]] as t", "Nest each of t"))
    end
  end

  it "answers a verb that calls itself" do
    with_wire do |_, notes, tools|
      notes.create(nil, "Loop", "Verb: Loop\n  Doc: d\n  Loop", format: "recipe")
      hostile(tools, wire_recipe("Loop"))
    end
  end

  {
    "one long quote"     => wire_recipe(%(Add text "#{"x" * 60_000}" to [[Log]])),
    "one long run of to" => wire_recipe("Add text \"a\" " + "to [[Log]] " * 5000),
    "one run of words"   => wire_recipe("Add text " + "a " * 30_000),
    "one run of braces"  => wire_recipe("Add text \"" + "{" * 60_000 + "\" to [[Log]]"),
    "499 names"          => "Recipe: r\n" + Array.new(498) { |i| "  Tasks of [[In]] as t#{i}" }.join('\n'),
  }.each do |what, recipe|
    it "answers #{what}" do
      with_wire do |_, notes, tools|
        hostile_notes(notes)
        hostile(tools, recipe)
      end
    end
  end

  it "refuses thousands of lines before reading them" do
    with_wire do |_, _, tools|
      recipe = "Recipe: r\n" + "  Set status of x to \"a\"\n" * 2000
      refused(tools, recipe).should eq("a recipe is at most 500 lines")
    end
  end

  it "refuses a line of links that nothing closes before reading it" do
    with_wire do |_, _, tools|
      recipe = wire_recipe("Delete " + "[[" * 30_000)
      refused(tools, recipe).should eq("a line of a recipe holds at most 100 [[")
    end
  end

  it "answers lines full of links that nothing closes" do
    with_wire do |_, notes, tools|
      hostile_notes(notes)
      line = "  Delete " + "[[" * 100 + "x" * 30
      hostile(tools, "Recipe: r\n" + Array.new(250, line).join(%(\n)))
    end
  end

  it "bounds the marks and the names in each" do
    with_wire do |_, notes, tools|
      hostile_notes(notes)
      steps = Array.new(200) { |i| "  Tasks of [[In]] as t#{i}" } + Array.new(200) { %(  Set status of nobody to "a") }
      answer = hostile(tools, "Recipe: r\n" + steps.join('\n')).as(WireAnswer)
      answer["issues"].as_a.size.should eq(20)
      answer["more"].as_i.should be > 0
      answer["issues"][0]["bound"].as_a.size.should be <= 40
    end
  end

  it "counts the reading of the text in its 2 seconds" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      hostile_notes(notes)
      tools = wire_tools(notes, db, Burl::MCP::RecipeLimits.new(hold: Time::Span.zero))
      answer = wire_run(tools, wire_recipe(%(Add text "a" to [[Log]])))
      answer.status.should eq("failed")
      wire_body(notes, notes.children(nil).find!(&.title.== "Log").id).should eq("")
    end
  end
end

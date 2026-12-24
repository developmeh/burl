require "./spec_helper"
require "./support/recipe_wire"

# A step that goes through a list calls its verb on the rest of the list, once
# per item. Told as deep as it ran, the answer of a long list could not be
# written ("Nesting of 100 is too deep"), after the run had committed
# (note 2963, round four).

private SUPPLIERS = "## Suppliers\n\n| Who | Due |\n| --- | --- |"

private MARK_SEEN = "Verb: Mark {t: tasks} as seen\n  Doc: Marks each.\n  t: the tasks\n" \
                    "  Decompose t as task and others\n  Set priority of task to \"S\"\n" \
                    "  Mark others as seen\n\n" \
                    "Verb: Mark {t: no tasks} as seen\n  Doc: Nothing is left.\n  t: the tasks"

# Nothing runs out of time here: the sizes are the subject.
private def unhurried : Burl::MCP::RecipeLimits
  now = Time.instant
  Burl::MCP::RecipeLimits.new(clock: -> { now })
end

private def list(notes : Burl::Notes, items : Int32) : Nil
  notes.create(nil, "Nn", (1..items).map { |i| "item #{i}" }.join('\n'), format: "todotxt")
end

private def add_rows : String
  wire_recipe(%(Tasks of [[Nn]] with status "open" as t),
    %(Add rows to table named "Suppliers" in [[Budget]] from t))
end

private def set_priority : String
  wire_recipe(%(Tasks of [[Nn]] with status "open" as t), %(Set priority of t to "A"))
end

# The list step of an answer: one array, a line for each thing done, and no
# call of the same verb inside it.
private def told(answer : WireAnswer, items : Int32) : Nil
  step = answer["steps"].as_a[1]
  under = step["steps"].as_a
  under.count(&.["changes"]?).should eq(items)
  under.count(&.["verb_note"]?).should eq(0)
end

private def rows(notes : Burl::Notes, id : Int64) : Int32
  wire_body(notes, id).lines.count(&.starts_with?("| item "))
end

describe "the answer of a step that goes through a list" do
  # 2,000: there is no limit on a list's length but the run's 2 s, and this
  # is more than that lets through.
  {60, 500, 2_000}.each do |items|
    it "tells #{items} rows added, previewed and run" do
      with_wire do |db, notes, _|
        tools = wire_tools(notes, db, unhurried)
        list(notes, items)
        budget = notes.create(nil, "Budget", SUPPLIERS)

        shown = wire_run(tools, add_rows, preview: true)
        shown.error.should be_false
        shown.status.should eq("preview")
        told(shown, items)
        rows(notes, budget.id).should eq(0)

        ran = wire_run(wire_tools(notes, db, unhurried), add_rows)
        ran.error.should be_false
        ran.status.should eq("ran")
        ran["run"].as_s.should_not be_empty
        told(ran, items)
        rows(notes, budget.id).should eq(items)
      end
    end

    it "tells #{items} priorities set, previewed and run" do
      with_wire do |db, notes, _|
        tools = wire_tools(notes, db, unhurried)
        list(notes, items)

        shown = wire_run(tools, set_priority)
        shown.error.should be_false
        shown.status.should eq("needs_base")
        told(shown, items)

        # A server that showed no preview tells the run in full.
        ran = wire_run(wire_tools(notes, db, unhurried), set_priority, base: shown["base"])
        ran.error.should be_false
        ran.status.should eq("ran")
        told(ran, items)
        wire_body(notes, notes.all.find!(&.title.== "Nn").id).lines.count(&.starts_with?("(A) ")).should eq(items)
      end
    end
  end

  it "tells a notebook's own verb that goes through a list the same way" do
    with_wire do |db, notes, _|
      notes.create(nil, "Mark seen", MARK_SEEN, format: "recipe")
      list(notes, 60)
      shown = wire_run(wire_tools(notes, db, unhurried),
        wire_recipe(%(Tasks of [[Nn]] with status "open" as t), %(Mark t as seen)), preview: true)
      shown.error.should be_false
      shown.status.should eq("preview")
      shown["steps"].as_a[1]["verb_note"].should eq("Mark seen")
      under = shown["steps"].as_a[1]["steps"].as_a
      under.count { |step| step["verb_note"]?.try(&.as_s) == "Mark seen" }.should eq(0)
      under.count { |step| step["verb_note"]?.try(&.as_s) == "Set priority" }.should eq(60)
    end
  end
end

private class FailingAnnouncer < Burl::MCP::Announcer
  def wrote : Nil
    raise "planted after the commit"
  end
end

private def failing : Burl::MCP::RecipeLimits
  Burl::MCP::RecipeLimits.new(answering: -> : Nil { raise "planted in the answer" })
end

# A run that has committed is never answered as a failure: an agent sends a
# failed recipe again, and would write it twice.
describe "a sent run whose answer cannot be made" do
  it "says it was written, with its run id, which takes it back" do
    with_wire do |db, notes, _|
      tools = wire_tools(notes, db, failing)
      log = notes.create(nil, "Log")
      answer = wire_run(tools, wire_recipe(%(Add text "a" to [[Log]])))
      answer.error.should be_false
      answer.status.should eq("ran")
      answer["wrote"].as_bool.should be_true
      answer["answer_failed"].as_s.should contain("Do not send it again")
      wire_body(notes, log.id).should eq("a")

      undone = JSON.parse(tools.call("burl_recipe_undo", JSON.parse(%({"run":#{answer["run"].to_json}}))))
      undone["status"].should eq("undone")
      undone["answer_failed"].as_s.should contain("taken back")
      wire_body(notes, log.id).should eq("")
    end
  end

  it "fails as before when nothing was written" do
    with_wire do |db, notes, _|
      tools = wire_tools(notes, db, failing)
      log = notes.create(nil, "Log")
      expect_raises(Exception, "planted") do
        tools.call("burl_recipe_run", JSON.parse(%({"recipe":#{wire_recipe(%(Add text "a" to [[Log]])).to_json},"preview":true})))
      end
      wire_body(notes, log.id).should eq("")
    end
  end

  it "says it was written when what follows the commit fails" do
    with_wire do |db, notes, _|
      tools = Burl::MCP::Tools.new(notes, db, FailingAnnouncer.new(notes, db), recipes: true)
      log = notes.create(nil, "Log")
      answer = wire_run(tools, wire_recipe(%(Add text "a" to [[Log]])))
      answer.error.should be_false
      answer.status.should eq("ran")
      answer["run"].as_s.should_not be_empty
      wire_body(notes, log.id).should eq("a")
    end
  end
end

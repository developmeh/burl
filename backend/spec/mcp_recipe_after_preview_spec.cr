require "./spec_helper"
require "./support/recipe_wire"

# Note 2963: a run that did what its preview showed does not show it again.
# It answers with counts and links. Every other run answers in full.
private DUE = wire_recipe(%(Tasks of [[Inbox]] with status "open" as t), %(Set due of t to "2026-12-31"))

private def inbox(notes : Burl::Notes) : Int64
  notes.create(nil, "Inbox", "call Ana\npay rent\n", format: "todotxt").id
end

private def preview_then_run(tools : Burl::MCP::Tools, recipe : String = DUE) : WireAnswer
  seen = wire_run(tools, recipe, preview: true)
  wire_run(tools, recipe, base: seen["base"])
end

private def short?(answer : WireAnswer) : Bool
  answer["as_previewed"]?.try(&.as_bool) == true && answer["steps"]?.nil?
end

describe "burl_recipe_run, after a preview of the same recipe" do
  it "says what was written in counts and note links, not every change again" do
    with_wire do |_, notes, tools|
      id = inbox(notes)
      ran = preview_then_run(tools)
      ran.status.should eq("ran")
      short?(ran).should be_true
      ran["changes"].as_h.values.sum(&.as_i).should eq(2)
      written = ran["notes"].as_a
      written.map(&.["id"].as_i64).should eq([id])
      written[0]["hash"].as_s.should eq(wire_hash(tools, id))
      written[0]["link"].as_s.should start_with("burl://note/")
      ran["run"].as_s.should_not be_empty
    end
  end

  it "does the same after an answer that asked for a base" do
    with_wire do |_, notes, tools|
      inbox(notes)
      asked = wire_run(tools, DUE)
      asked.status.should eq("needs_base")
      short?(wire_run(tools, DUE, base: asked["base"])).should be_true
    end
  end

  it "answers in full where no preview was made" do
    with_wire do |_, notes, tools|
      id = inbox(notes)
      ran = wire_run(tools, DUE, base: wire_base(tools, id))
      ran.status.should eq("ran")
      short?(ran).should be_false
      ran["steps"].as_a.should_not be_empty
    end
  end

  it "answers in full where the preview was of another recipe" do
    with_wire do |_, notes, tools|
      id = inbox(notes)
      wire_run(tools, DUE.sub("12-31", "12-30"), preview: true)
      short?(wire_run(tools, DUE, base: wire_base(tools, id))).should be_false
    end
  end

  it "answers in full where what was written is not what was shown" do
    with_wire do |_, notes, tools|
      id = inbox(notes)
      wire_run(tools, DUE, preview: true)
      notes.set_body(id, "call Ana\npay rent\nbuy milk\n")
      ran = wire_run(tools, DUE, base: wire_base(tools, id))
      ran.status.should eq("ran")
      short?(ran).should be_false
    end
  end

  it "answers in full the second time" do
    with_wire do |_, notes, tools|
      id = inbox(notes)
      add = wire_recipe(%(Add text "more" to [[Inbox]]))
      wire_run(tools, add, preview: true)
      short?(wire_run(tools, add, base: wire_base(tools, id))).should be_true
      short?(wire_run(tools, add, base: wire_base(tools, id))).should be_false
    end
  end
end

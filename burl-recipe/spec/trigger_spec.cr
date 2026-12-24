require "./spec_helper"

# Plan 430, slice TRIGGER: the `Trigger:` line under `Recipe:`, beside
# `Schedule:`. Reading and linting it only; nothing here starts a run.
private TRIGGER_TITLES = {"Inbox" => 10_i64, "Old" => 11_i64}

private def trigger_note(*lines : String) : BurlRecipe::NoteModule
  BurlRecipe::Parser.note(lines.join('\n'))
end

private def trigger_marks(*lines : String) : Array({Int32, String, Bool})
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { TRIGGER_TITLES[ref.target]? }
  archive = BurlRecipe::Signature.new("Archive {id: note}", "note.archive",
    BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn)
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [archive],
    archived: Set{11_i64})
  BurlRecipe::Linter.new(lines.join('\n'), vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
    .reject(&.message.==(BurlRecipe::Linter::ARCHIVE_NOTE))
    .map { |p| {p.line, p.message, p.info} }
end

private FORM = "A trigger says which notes: \"Trigger: the notes under [[Note]] change\"."
private GOOD = "  Trigger: the notes under [[Inbox]] change"

describe "a Trigger: line" do
  it "is a meta line of a recipe, beside Schedule:" do
    m = trigger_note("Recipe: R", "  Schedule: a day starts", GOOD, "  Archive [[Old]]")
    m.problems.should be_empty
    m.blocks[0].lines.compact_map(&.as?(BurlRecipe::Meta)).map { |x| {x.key, x.value} }.should eq [
      {"Schedule", "a day starts"},
      {"Trigger", "the notes under [[Inbox]] change"},
    ]
  end

  it "names the note it watches" do
    BurlRecipe::Trigger.ref_of(trigger_note("Recipe: R", GOOD)).try(&.target).should eq "Inbox"
  end

  it "names no note when the line does not read" do
    {"  Trigger: the notes under \"Inbox\" change", "  Trigger: [[Inbox]] changes"}.each do |line|
      BurlRecipe::Trigger.ref_of(trigger_note("Recipe: R", line)).should be_nil
    end
    # The control: the same recipe with a line that reads.
    BurlRecipe::Trigger.ref_of(trigger_note("Recipe: R", GOOD)).should_not be_nil
  end

  it "passes the linter when its note is there" do
    trigger_marks("Recipe: R", GOOD, "  Archive [[Inbox]]").should be_empty
  end

  it "is marked with its form when it says anything else" do
    {"  Trigger:", "  Trigger: a note is added under [[Inbox]]", "  Trigger: the notes under \"Inbox\" change",
     "  Trigger: the notes under [[Inbox]] change twice", "  Trigger: the notes under [[Inbox]]"}.each do |line|
      trigger_marks("Recipe: R", line, "  Archive [[Inbox]]").should eq [{2, FORM, false}]
    end
  end

  it "is marked when no note has that title" do
    trigger_marks("Recipe: R", "  Trigger: the notes under [[Nope]] change", "  Archive [[Inbox]]")
      .should eq [{2, "No note is titled \"Nope\".", false}]
  end

  it "takes a gray note for an archived one" do
    trigger_marks("Recipe: R", "  Trigger: the notes under [[Old]] change", "  Archive [[Inbox]]")
      .should eq [{2, "Old is archived.", true}]
  end

  it "takes no date word in its link, which would watch another note each day" do
    trigger_marks("Recipe: R", "  Trigger: the notes under [[{today}]] change", "  Archive [[Inbox]]")
      .should eq [{2, "A trigger names one note, so its link takes no date word.", false}]
  end

  it "is one to a recipe" do
    trigger_marks("Recipe: R", GOOD, GOOD, "  Archive [[Inbox]]")
      .should eq [{3, "A recipe has one Trigger: line.", false}]
  end

  it "is moved up when it stands under a step" do
    m = trigger_note("Recipe: R", "  Archive [[Inbox]]", GOOD)
    m.problems.map(&.message).should eq ["Move this Trigger line up, under Recipe: and above the first step"]
  end

  it "belongs in a recipe, and a verb says so" do
    trigger_marks("Recipe: R", "  Archive [[Inbox]]", "", "Verb: Put away {x: note}", "  Doc: d", "  x: it",
      GOOD, "  Archive x")
      .map(&.[1]).should contain "A verb runs when it is called; a trigger belongs in a recipe note."
  end

  it "is not read as a header when it is not indented" do
    marks = trigger_note("Recipe: R", "Trigger: the notes under [[Inbox]] change").problems.map(&.message)
    marks.should_not be_empty
    marks.any?(&.includes?("is not a header")).should be_false
  end
end

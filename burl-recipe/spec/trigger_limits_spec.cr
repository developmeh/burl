require "./spec_helper"

# Plan 430, slice TRIGGERLIMITS (note 2997): the `Wait:` and `Limit:` lines
# beside `Trigger:`. Reading and marking them only. Every `limits_` and
# `LIMITS_` name is this file's own.
private LIMITS_TRIGGER = "  Trigger: the notes under [[Inbox]] change"

private def limits_note(*lines : String) : BurlRecipe::NoteModule
  BurlRecipe::Parser.note((["Recipe: R"] + lines.to_a + ["  Archive [[Inbox]]"]).join('\n'))
end

private def limits_of(*lines : String) : BurlRecipe::Trigger::Limits?
  BurlRecipe::Trigger.limits_of(limits_note(*lines))
end

private def limits_marks(*lines : String) : Array({Int32, String})
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Inbox" ? 10_i64 : nil }
  archive = BurlRecipe::Signature.new("Archive {id: note}", "note.archive",
    BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn)
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [archive])
  text = (["Recipe: R"] + lines.to_a + ["  Archive [[Inbox]]"]).join('\n')
  BurlRecipe::Linter.new(text, vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
    .reject(&.message.==(BurlRecipe::Linter::ARCHIVE_NOTE))
    .map { |p| {p.line, p.message} }
end

private LIMITS_WAIT  = "A wait says how long, as in \"Wait: 15 seconds\": no longer than 1 hour."
private LIMITS_LIMIT = "A limit is \"Limit: once every 10 seconds\", \"Limit: 100 runs a day\" or " \
                       "\"Limit: 500 found notes\": a whole number above 0, of at most 9 digits."

describe "the Wait: and Limit: lines of a recipe" do
  it "say nothing when they are left out" do
    said = limits_of(LIMITS_TRIGGER).not_nil!
    {said.wait, said.spacing, said.per_day}.should eq({nil, nil, nil})
  end

  it "are read in every unit" do
    { {"200 ms", 200.milliseconds}, {"0 ms", Time::Span.zero}, {"1 second", 1.second},
     {"15 seconds", 15.seconds}, {"1 minute", 1.minute}, {"2 minutes", 2.minutes},
     {"1 hour", 1.hour} }.each do |(written, span)|
      limits_of(LIMITS_TRIGGER, "  Wait: #{written}").try(&.wait).should eq span
      limits_marks(LIMITS_TRIGGER, "  Wait: #{written}").should be_empty
    end
  end

  it "read a spacing and a count a day, one line of each" do
    lines = {LIMITS_TRIGGER, "  Limit: once every 10 seconds", "  Limit: 1000 runs a day"}
    said = limits_of(*lines).not_nil!
    {said.spacing, said.per_day}.should eq({10.seconds, 1000})
    limits_marks(*lines).should be_empty
    limits_of(LIMITS_TRIGGER, "  Limit: once every 2 minutes").try(&.spacing).should eq 2.minutes
  end

  # Paul, REVIEW 2998: a recipe may raise its own as far as it likes.
  it "take any limit above 0, down to a millisecond and up to 9 digits" do
    said = limits_of(LIMITS_TRIGGER, "  Limit: once every 1 ms", "  Limit: 999999999 runs a day").not_nil!
    {said.spacing, said.per_day}.should eq({1.millisecond, 999_999_999})
    limits_of(LIMITS_TRIGGER, "  Limit: once every 48 hours").try(&.spacing).should eq 48.hours
  end

  it "read any number of runs a day in words" do
    lines = {LIMITS_TRIGGER, "  Limit: any number of runs a day"}
    limits_of(*lines).try(&.per_day).should eq BurlRecipe::Trigger::ANY_NUMBER
    limits_marks(*lines).should be_empty
  end

  # burl never changes a number quietly: a wrong line is marked, and the
  # recipe says nothing it could run by.
  it "are marked, and read as nothing, in other words or other numbers" do
    hundred = "9" * 100
    {"Wait: 61 minutes", "Wait: 2 hours", "Wait: -1 seconds", "Wait: 1.5 seconds", "Wait: soon",
     "Wait: 15", "Wait:",
     "Wait: 007 seconds", "Wait: +5 seconds", "Wait: #{hundred} ms"}.each do |line|
      limits_marks(LIMITS_TRIGGER, "  #{line}").should eq [{3, LIMITS_WAIT}]
      limits_of(LIMITS_TRIGGER, "  #{line}").should be_nil
    end
    {"Limit: once every 0 seconds", "Limit: once every -1 seconds", "Limit: 0 runs a day",
     "Limit: 1000000000 runs a day", "Limit: #{hundred} runs a day", "Limit: 05 runs a day",
     "Limit: 10", "Limit: off", "Limit:"}.each do |line|
      limits_marks(LIMITS_TRIGGER, "  #{line}").should eq [{3, LIMITS_LIMIT}]
      limits_of(LIMITS_TRIGGER, "  #{line}").should be_nil
    end
  end

  it "are one of each" do
    limits_marks(LIMITS_TRIGGER, "  Wait: 1 second", "  Wait: 2 seconds")
      .should eq [{4, "A recipe has one Wait: line."}]
    limits_of(LIMITS_TRIGGER, "  Wait: 1 second", "  Wait: 2 seconds").should be_nil
    {"once every 2 seconds", "20 runs a day"}.each do |said|
      limits_marks(LIMITS_TRIGGER, "  Limit: #{said}", "  Limit: #{said}")
        .should eq [{4, "A recipe has one Limit: line of each kind."}]
    end
  end

  it "need a Trigger: line" do
    {"Wait: 1 second", "Limit: 20 runs a day"}.each do |line|
      word = line.split(':').first
      limits_marks("  #{line}").should eq [{2, "#{word}: is for a recipe with a Trigger: line."}]
    end
  end

  it "are moved up when they stand under a step" do
    {"Wait: 1 second", "Limit: 20 runs a day"}.each do |line|
      word = line.split(':').first
      note = BurlRecipe::Parser.note("Recipe: R\n#{LIMITS_TRIGGER}\n  Archive [[Inbox]]\n  #{line}")
      note.problems.map(&.message)
        .should eq ["Move this #{word} line up, under Recipe: and above the first step"]
    end
  end
end

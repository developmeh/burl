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
private LIMITS_LIMIT = "A limit is \"Limit: once every 10 seconds\" or \"Limit: 100 runs a day\": " \
                       "at least #{BurlRecipe::Trigger::LEAST_SPACING_SECONDS} second apart, " \
                       "at most #{BurlRecipe::Trigger::MOST_RUNS_A_DAY} runs a day."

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
    {said.spacing, said.per_day}.should eq({10, 1000})
    limits_marks(*lines).should be_empty
    limits_of(LIMITS_TRIGGER, "  Limit: once every 2 minutes").try(&.spacing).should eq 120
  end

  it "take each bound itself" do
    least, most = BurlRecipe::Trigger::LEAST_SPACING_SECONDS, BurlRecipe::Trigger::MOST_RUNS_A_DAY
    said = limits_of(LIMITS_TRIGGER, "  Limit: once every #{least} second", "  Limit: #{most} runs a day").not_nil!
    {said.spacing, said.per_day}.should eq({least, most})
  end

  # burl never changes a number quietly: a wrong line is marked, and the
  # recipe says nothing it could run by.
  it "are marked, and read as nothing, past a bound or in other words" do
    over = BurlRecipe::Trigger::MOST_RUNS_A_DAY + 1
    {"Wait: 61 minutes", "Wait: 2 hours", "Wait: -1 seconds", "Wait: 1.5 seconds", "Wait: soon",
     "Wait: 15", "Wait:"}.each do |line|
      limits_marks(LIMITS_TRIGGER, "  #{line}").should eq [{3, LIMITS_WAIT}]
      limits_of(LIMITS_TRIGGER, "  #{line}").should be_nil
    end
    {"Limit: once every 0 seconds", "Limit: once every 500 ms", "Limit: 0 runs a day",
     "Limit: #{over} runs a day", "Limit: 10", "Limit: off", "Limit:"}.each do |line|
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

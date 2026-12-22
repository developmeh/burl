require "./spec_helper"

describe BurlRecipe::Pattern do
  it "reads a verb pattern's typed slots, in order" do
    slots = BurlRecipe::Pattern.slots("Rename {id: note} to {title: text}")
    slots.map { |s| {s.name, s.kind} }.should eq [
      {"id", BurlRecipe::Kind::Note},
      {"title", BurlRecipe::Kind::Text},
    ]
  end

  it "reads a pattern into its words and slots" do
    elements = BurlRecipe::Pattern.elements("Move open tasks of {project: text} from {from: note}")
    elements.map { |e| e.is_a?(BurlRecipe::Slot) ? "{#{e.name}}" : e }.should eq [
      "Move", "open", "tasks", "of", "{project}", "from", "{from}",
    ]
  end

  it "refuses an unmatched brace" do
    expect_raises(BurlRecipe::BadPattern, /unmatched brace/) { BurlRecipe::Pattern.slots("Tidy {x: note") }
  end

  it "refuses a slot with no kind, no name, or a kind that is not one" do
    expect_raises(BurlRecipe::BadPattern, /is not \{name: kind\}/) { BurlRecipe::Pattern.slots("Tidy {x}") }
    expect_raises(BurlRecipe::BadPattern, /has no name/) { BurlRecipe::Pattern.slots("Tidy {: note}") }
    expect_raises(BurlRecipe::BadPattern, /is not a kind/) { BurlRecipe::Pattern.slots("Tidy {x: folder}") }
  end

  # The runner passes context such as `_run_today` beside a verb's own
  # arguments, so no slot may start with `_` and collide with it.
  it "refuses a slot whose name starts with _" do
    expect_raises(BurlRecipe::BadPattern, /names starting with _ are burl's/) { BurlRecipe::Pattern.slots("Tidy {_x: note}") }
  end
end

describe BurlRecipe::Kind do
  it "says how a value of each kind travels in JSON: a note by its id, a row as an object and rows as a list of them, the rest as text" do
    BurlRecipe::Kind.values.map { |k| {k, k.json_type} }.should eq [
      {BurlRecipe::Kind::Note, "integer"},
      {BurlRecipe::Kind::Attachment, "string"},
      {BurlRecipe::Kind::Date, "string"},
      {BurlRecipe::Kind::Text, "string"},
      {BurlRecipe::Kind::Row, "object"},
      {BurlRecipe::Kind::Rows, "array"},
      {BurlRecipe::Kind::Task, "object"},
      {BurlRecipe::Kind::Tasks, "array"},
      {BurlRecipe::Kind::Notes, "array"},
      {BurlRecipe::Kind::Attachments, "array"},
      {BurlRecipe::Kind::Heading, "object"},
      {BurlRecipe::Kind::Headings, "array"},
      {BurlRecipe::Kind::Line, "object"},
      {BurlRecipe::Kind::Lines, "array"},
      {BurlRecipe::Kind::Code, "object"},
      {BurlRecipe::Kind::Codes, "array"},
    ]
  end
end

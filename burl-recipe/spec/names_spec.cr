require "./spec_helper"

# Plan 430, slice NAMES (note 2884; Paul, 2026-12-21: "I also want tooltips
# and syntax highlighting to show whats a bound variable and its preview
# value"). One list of every place a name stands in a recipe: where it is
# bound and where it is read, with its kind and the line that bound it.
# The ink, the lit uses and the value card all read this list.

private NAMES_TITLES = {"Inbox" => 1_i64, "Today" => 2_i64, "Team" => 3_i64}

private def names_vocabulary : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "tasks.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Make {title: text} with {rows: rows}", "note.make", nil, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { NAMES_TITLES[ref.target]? }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
end

private def places(body : String) : Array(BurlRecipe::Names::Place)
  BurlRecipe::Names.places(body, names_vocabulary, 9_i64)
end

# Each place as {line, the text it covers, the line that bound the name}.
private def seen(body : String) : Array({Int32, String, Int32})
  lines = body.split('\n')
  places(body).map { |p| {p.line, lines[p.line - 1][p.start...p.stop], p.bound} }
end

private OPEN = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as late\n"

describe BurlRecipe::Names do
  # Predicted: the name after `as`, then its use in the next step.
  it "gives a name where it is bound and where it is read" do
    body = OPEN + "  Move late to [[Today]]"
    seen(body).should eq [{2, "late", 2}, {3, "late", 2}]
    places(body).map(&.binds).should eq [true, false]
    places(body).map(&.kind).should eq [BurlRecipe::Kind::Tasks, BurlRecipe::Kind::Tasks]
  end

  # Predicted: each `{word}` of a quote is a place of its own, braces
  # included, and the words between them are none.
  it "finds each name inside a quote" do
    body = OPEN + "  Rename [[Inbox]] to \"{late} and {late}, late\" as box"
    seen(body).should eq [{2, "late", 2}, {3, "{late}", 2}, {3, "{late}", 2}, {3, "box", 3}]
  end

  # burl-coordinator, 2026-12-21: date words are colored like names. No
  # line binds one, so its line is 0.
  it "gives a date word as a name no line bound" do
    body = "Recipe: R\n  Rename [[Inbox]] to \"{today}\""
    seen(body).should eq [{2, "{today}", 0}]
    places(body).first.kind.should eq BurlRecipe::Kind::Date
  end

  # Predicted: a list's last name is the rest, a list; the ones before it
  # are one item each (RL8, REVIEW 2468 item 1).
  it "gives every name after as, each with its own kind" do
    body = OPEN + "  Decompose late as next and others"
    places(body).select { |p| p.binds && p.line == 3 }.map { |p| {p.name, p.kind} }
      .should eq [{"next", BurlRecipe::Kind::Task}, {"others", BurlRecipe::Kind::Tasks}]
  end

  # Slice NAMES: "A word that is no name keeps the plain color, so a typing
  # mistake shows at once."
  it "leaves out a word that is no name, in a slot and in a quote" do
    seen(OPEN + "  Move lat to [[Today]]").should eq [{2, "late", 2}]
    seen(OPEN + "  Rename [[Inbox]] to \"{lat}\"").should eq [{2, "late", 2}]
  end

  # A name is read below the line that binds it, never above.
  it "leaves out a name read before it is bound" do
    body = "Recipe: R\n  Move late to [[Today]]\n  Tasks of [[Inbox]] with status \"open\" as late"
    seen(body).should eq [{3, "late", 3}]
  end

  # The line being typed reads as no step until it is finished. Its names
  # keep their color while it is typed, so they do not flash off.
  it "finds bound names on a step no verb reads yet" do
    seen(OPEN + "  Move late to").should eq [{2, "late", 2}, {3, "late", 2}]
    seen(OPEN + "  Frob \"{late}\" lat").should eq [{2, "late", 2}, {3, "{late}", 2}]
  end

  # A verb's own words are its words, though a name is spelled the same.
  it "leaves out a step's own words, though a name is spelled the same" do
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as to\n  Move to to [[Today]]"
    lines = body.split('\n')
    place = places(body).find!(&.line.== 3)
    place.start.should eq 7
    lines[2][place.start...place.stop].should eq "to"
    places(body).count(&.line.== 3).should eq 1
  end

  # SPEC 1, *Names*: a verb sees its slots and the date words, and nothing
  # of its caller's names.
  it "keeps each block's names apart, a verb's slots among them" do
    body = OPEN + "  Sweep late\n\nVerb: Sweep {late: tasks}\n  Doc: d\n  late: the tasks\n  Move late to [[Today]]"
    all = places(body)
    all.select(&.line.<= 3).map(&.bound).uniq!.should eq [2]
    all.select(&.line.> 3).map { |p| {p.line, p.bound} }.should eq [{5, 5}, {7, 5}, {8, 5}]
    head = all.find!(&.line.== 5)
    body.split('\n')[4][head.start...head.stop].should eq "late"
    head.binds.should be_true
    BurlRecipe::Names.uses(all, all.first).map(&.line).should eq [2, 3]
    BurlRecipe::Names.uses(all, head).map(&.line).should eq [5, 7, 8]
  end

  # SPEC 1, *Values in quotes*: in a step given rows, `{field}` reads that
  # field of each row, and wins over a bound name with the same word.
  it "reads a row's field as the table's, over a bound name with the same word" do
    body = OPEN + "  Make \"{late}\" with:\n    | late | due     |\n    | Ana  | {today} |"
    seen(body).should eq [{2, "late", 2}, {3, "{late}", 4}, {5, "{today}", 0}]
  end

  # Characters, not bytes, as every column the editor asks for is.
  it "counts columns in characters" do
    body = OPEN + "  Rename [[Inbox]] to \"\u00e9t\u00e9 {late}\""
    seen(body).last.should eq({3, "{late}", 2})
  end

  # A second `as late` is marked and binds nothing, so it is no name.
  it "leaves out a name that could not be bound" do
    body = OPEN + "  Tasks of [[Today]] with status \"open\" as late"
    seen(body).should eq [{2, "late", 2}]
  end

  # A fence's first line is a note line, so its places are the note's.
  it "numbers a fence's places from the note" do
    fence = "Tasks of [[Inbox]] with status \"open\" as late\nMove late to [[Today]]"
    BurlRecipe::Names.places(fence, names_vocabulary, 9_i64, fence: true, first: 12)
      .map { |p| {p.line, p.bound} }.should eq [{12, 12}, {13, 12}]
  end

  # What the pointer and the caret ask. The column after a name's last
  # letter is outside it for the pointer; the caret may stand there.
  it "finds the place at a column" do
    all = places(OPEN + "  Move late to [[Today]]")
    BurlRecipe::Names.at(all, 3, 7).try(&.name).should eq "late"
    BurlRecipe::Names.at(all, 3, 10).try(&.name).should eq "late"
    BurlRecipe::Names.at(all, 3, 11).should be_nil
    BurlRecipe::Names.at(all, 3, 11, caret: true).try(&.name).should eq "late"
    BurlRecipe::Names.at(all, 3, 3).should be_nil
  end

  # Slice NAMES: "A field takes it too". The place is the whole of
  # `next.due`, and its name is still `next`, so its uses light together.
  it "gives a field as a place of the name before its dot" do
    body = OPEN + "  Decompose late as next and others\n  Rename [[Inbox]] to \"due {next.due}\""
    place = places(body).find!(&.line.== 4)
    {place.name, place.field, place.kind}.should eq({"next", "due", BurlRecipe::Kind::Task})
    seen(body).last.should eq({4, "{next.due}", 3})
    BurlRecipe::Names.uses(places(body), place).map(&.line).should eq [3, 4]
  end

  # A field no task has keeps the plain color, so the mistake shows.
  it "leaves out a field its value has not got" do
    body = OPEN + "  Decompose late as next and others\n  Rename [[Inbox]] to \"{next.colour}\""
    places(body).count(&.line.== 4).should eq 0
    word = OPEN + "  Decompose late as next and others\n  Move next.colour to [[Today]]"
    seen(word).last.should eq({4, "next", 3})
  end

  # A text block fills what is in braces, but not in backticks; a code
  # fence is copied exactly (Paul, 2026-12-21).
  it "finds names in a text block at their own columns, and none in a code fence" do
    block = OPEN + "  Rename [[Inbox]] to:\n    \"\"\"\n    On {today}\n      see {late} and `{late}`\n    \"\"\""
    seen(block).should eq [{2, "late", 2}, {5, "{today}", 0}, {6, "{late}", 2}]
    seen(OPEN + "  Rename [[Inbox]] to:\n    ```\n    {late}\n    ```").should eq [{2, "late", 2}]
  end
end

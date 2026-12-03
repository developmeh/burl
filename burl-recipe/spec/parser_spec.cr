require "./spec_helper"

private def note(*lines : String) : BurlRecipe::NoteModule
  BurlRecipe::Parser.note(lines.join('\n'))
end

private def messages(m : BurlRecipe::NoteModule) : Array({Int32, String})
  m.problems.map { |p| {p.line, p.message} }
end

private def steps(block : BurlRecipe::Block) : Array(BurlRecipe::Step)
  block.lines.compact_map(&.as?(BurlRecipe::Step))
end

describe BurlRecipe::Parser do
  describe "blocks" do
    it "reads a recipe and the private verb after it as two blocks" do
      m = note(
        "Recipe: File home tasks",
        "  Doc: Files the home tasks.",
        "  Open tasks of [[Inbox]] as inbox",
        "  File inbox into [[Today]]",
        "",
        "Verb: File {items: tasks} into {dest: note}",
        "  Doc: Moves the tasks.",
        "  items: the tasks to file",
        "  dest: where they go",
        "  Move items to dest")
      m.problems.should be_empty
      m.blocks.map { |b| {b.kind, b.line, b.head} }.should eq [
        {BurlRecipe::BlockKind::Recipe, 1, "File home tasks"},
        {BurlRecipe::BlockKind::Verb, 6, "File {items: tasks} into {dest: note}"},
      ]
      m.export.try(&.kind).should eq BurlRecipe::BlockKind::Recipe
      steps(m.blocks[0]).map(&.line).should eq [3, 4]
      m.blocks[1].lines.compact_map(&.as?(BurlRecipe::Meta)).map(&.key).should eq %w[Doc items dest]
    end

    it "says where a verb's pattern starts" do
      block = note("Verb: Tidy {x: note}", "  Doc: d", "  x: it").blocks[0]
      block.head_at.should eq 6
    end

    it "reads a note with no header as steps, as before" do
      m = note("Archive [[Old]]", "Rename [[A]] to \"B\"")
      m.problems.should be_empty
      m.blocks[0].kind.headless?.should be_true
      steps(m.blocks[0]).size.should eq 2
    end

    it "skips blank lines and # comment lines" do
      m = note("Recipe: R", "", "  # a comment", "  Archive [[Old]]")
      m.problems.should be_empty
      m.blocks[0].lines.size.should eq 1
    end

    it "marks a second Recipe: block" do
      m = note("Recipe: A", "  Archive [[A]]", "Recipe: B", "  Archive [[B]]")
      messages(m).map(&.[0]).should eq [3]
      messages(m)[0][1].should contain "first block"
    end

    it "marks a header that does not start its line, and still reads it" do
      m = note("  Recipe: R", "  Archive [[A]]")
      messages(m).should eq [{1, "Remove the space before Recipe:, since a header starts at the start of its line"}]
      m.blocks[0].kind.recipe?.should be_true
    end

    it "marks a word that reads like a header and is not one" do
      m = note("Recipe: R", "  Archive [[A]]", "Scenario: S", "  Archive [[B]]")
      messages(m).first.should eq({3, "Scenario: is not a header. Use Recipe:, Verb:, Background: or Example:, or indent this line as a step"})
    end

    it "marks a verb whose pattern starts with Given, When, Then or And" do
      m = note("Verb: Then tidy {x: note}", "  Doc: d", "  x: it")
      p = m.problems.first
      {p.line, p.start, p.stop}.should eq({1, 6, 10})
      p.message.should contain "Then"
    end
  end

  describe "indentation" do
    it "marks a step that is not indented under its header, and still reads it" do
      m = note("Recipe: R", "Archive [[Old]]")
      messages(m).should eq [{2, "Indent this line under its header, like the other lines of its block"}]
      steps(m.blocks[0]).size.should eq 1
    end

    it "marks a meta line that is not indented" do
      m = note("Recipe: R", "Doc: d", "  Archive [[Old]]")
      messages(m).map(&.[0]).should eq [2]
    end

    it "marks a line deeper than the block's other lines" do
      m = note("Recipe: R", "  Archive [[A]]", "    Archive [[B]]")
      messages(m).map(&.[0]).should eq [3]
      messages(m)[0][1].should contain "deeper"
    end

    it "marks a line shallower than the block's other lines" do
      m = note("Recipe: R", "    Archive [[A]]", "  Archive [[B]]")
      messages(m)[0][1].should contain "in its block"
    end
  end

  describe "meta lines" do
    it "reads a recipe's Doc:, Schedule: and conditions" do
      m = note("Recipe: R", "  Doc: Does it.", "  Schedule: every weekday at 07:00",
        "  Skip if missed", "  Only if [[Inbox]] has 1 open task", "  Archive [[A]]")
      m.problems.should be_empty
      metas = m.blocks[0].lines.compact_map(&.as?(BurlRecipe::Meta))
      metas.map { |x| {x.key, x.value} }.should eq [
        {"Doc", "Does it."},
        {"Schedule", "every weekday at 07:00"},
        {"Skip if", "missed"},
        {"Only if", "[[Inbox]] has 1 open task"},
      ]
      metas[1].value_at.should eq 12
    end

    it "marks a meta line after a step, and still reads it as meta" do
      m = note("Recipe: R", "  Archive [[A]]", "  Schedule: a day starts")
      p = m.problems.first
      {p.line, p.start, p.stop}.should eq({3, 2, 12})
      p.message.should eq "Move this Schedule line up, under Recipe: and above the first step"
      m.blocks[0].lines.last.is_a?(BurlRecipe::Meta).should be_true
    end

    it "reads a slot-like line after a verb's steps as a step" do
      m = note("Verb: V {x: note}", "  Doc: d", "  x: it", "  Archive x", "  y: later")
      m.problems.should be_empty
      steps(m.blocks[0]).map(&.line).should eq [4, 5]
    end
  end

  describe "steps" do
    it "reads past a leading keyword, and keeps it" do
      step = steps(note("Recipe: R", "  Then Archive [[A]]").blocks[0]).first
      step.keyword.try(&.text).should eq "Then"
      step.tokens.map(&.text).should eq ["Archive", "[[A]]"]
    end

    it "reads the name after as" do
      step = steps(note("Recipe: R", "  Open tasks of [[Inbox]] as inbox").blocks[0]).first
      step.binding.try(&.text).should eq "inbox"
      step.tokens.size.should eq 4
    end

    it "gives a step ending in : the table under it" do
      m = note("Recipe: R",
        "  Make note \"{name}\" under [[People]] from template [[Person]] with:",
        "    | name | due        |",
        "    | Ana  | 2026-12-01 |",
        "    | Ben  | 2026-12-03 |",
        "  Archive [[Old]]")
      m.problems.should be_empty
      step = steps(m.blocks[0]).first
      step.tokens.last.text.should eq "with"
      table = step.attached.as(BurlRecipe::DataTable)
      table.fields.should eq ["name", "due"]
      table.rows.should eq [["Ana", "2026-12-01"], ["Ben", "2026-12-03"]]
      steps(m.blocks[0]).last.line.should eq 6
    end

    it "keeps the name after as on a step that takes a table" do
      m = note("Recipe: R", "  Rows of the table as people:", "    | name |", "    | Ana  |")
      step = steps(m.blocks[0]).first
      step.binding.try(&.text).should eq "people"
      step.attached.should_not be_nil
    end

    it "marks a table row with the wrong number of cells" do
      m = note("Recipe: R", "  Use:", "    | a | b |", "    | 1 |")
      messages(m).should eq [{4, "Give this row 2 cells, one for each field the first row names; it has 1"}]
    end

    it "gives a step ending in : the text block under it, with its format" do
      m = note("Recipe: R", "  Write into [[Inbox]]:", "    \"\"\"todo.txt", "    Call the plumber +home",
        "      indented", "    \"\"\"", "  Archive [[Old]]")
      m.problems.should be_empty
      text = steps(m.blocks[0]).first.attached.as(BurlRecipe::DocString)
      text.format.should eq "todo.txt"
      text.text.should eq "Call the plumber +home\n  indented"
    end

    it "marks a text block that never closes" do
      m = note("Recipe: R", "  Write into [[Inbox]]:", "    \"\"\"", "    text")
      messages(m).should eq [{3, "Close this text block with a line holding only \"\"\""}]
    end

    it "marks a step ending in : with nothing under it" do
      m = note("Recipe: R", "  Use:", "  Archive [[A]]")
      messages(m).map(&.[0]).should eq [2]
    end

    it "marks JSON that does not read" do
      m = note("Recipe: R", %(  Make people from {"name": }))
      p = m.problems.first
      {p.line, p.start}.should eq({2, 19})
    end
  end

  describe "examples" do
    it "reads Background, Sample, Run and Expect" do
      m = note(
        "Recipe: R",
        "  Archive [[A]]",
        "Background:",
        "  Sample [[Inbox]]:",
        "    \"\"\"todo.txt",
        "    Call the plumber +home",
        "    \"\"\"",
        "Example: it files once",
        "  Run",
        "  Expect [[Today]] has 1 open task")
      m.problems.should be_empty
      m.blocks.map(&.kind).should eq [BurlRecipe::BlockKind::Recipe, BurlRecipe::BlockKind::Background, BurlRecipe::BlockKind::Example]
      sample = m.blocks[1].lines.first.as(BurlRecipe::Sample)
      sample.target.try(&.text).should eq "[[Inbox]]"
      sample.text.try(&.format).should eq "todo.txt"
      m.blocks[2].lines[0].as(BurlRecipe::RunLine).call.should be_nil
      m.blocks[2].lines[1].as(BurlRecipe::Expect).tokens.map(&.text).should eq ["[[Today]]", "has", "1", "open", "task"]
    end

    it "reads the call a Run line names in a verb module" do
      m = note("Verb: File {i: tasks} into {d: note}", "  Doc: d", "  i: x", "  d: y", "  Archive d",
        "Example: e", "  Run File items into [[Today]]")
      call = m.blocks[1].lines[0].as(BurlRecipe::RunLine).call
      call.try(&.tokens.map(&.text)).should eq ["File", "items", "into", "[[Today]]"]
    end

    it "marks a sample that names no note" do
      m = note("Recipe: R", "  Archive [[A]]", "Example: e", "  Sample Inbox", "  Run")
      messages(m).map(&.[0]).should eq [4]
    end
  end

  describe "fences" do
    it "reads a fence's lines as steps alone, numbered from the note" do
      m = BurlRecipe::Parser.fence(["Archive [[Old]]", "Doc: not meta here"], 7)
      m.blocks.map(&.kind).should eq [BurlRecipe::BlockKind::Fence]
      steps(m.blocks[0]).map(&.line).should eq [7, 8]
      m.problems.should be_empty
    end
  end

  # Every reader dispatches on a line with `case ... in`, so a new kind of
  # line is a compile error in each reader that does not handle it
  # (ADR-0064, ruling 12). This one names them all.
  it "names every kind of line" do
    names = note("Recipe: R", "  Doc: d", "  Archive [[A]]", "Example: e", "  Sample [[S]]:",
      "    \"\"\"", "    \"\"\"", "  Run", "  Expect [[S]] has 0 rows").blocks.flat_map(&.lines).map do |line|
      case line
      in BurlRecipe::Step    then "step"
      in BurlRecipe::Meta    then "meta"
      in BurlRecipe::Sample  then "sample"
      in BurlRecipe::RunLine then "run"
      in BurlRecipe::Expect  then "expect"
      end
    end
    names.should eq %w[meta step sample run expect]
  end
end

require "./spec_helper"

# A shape mark with one right answer carries its fix, and `Fix` applies
# them as go fmt rewrites a file (plan 430, RECIPEFIX; Paul, REVIEW 2151).
# A fix moves and indents lines and changes no word; a mark with more
# than one answer has none, and neither does any other mark on its line.

private def note(*lines : String) : String
  lines.join('\n')
end

private def problems(text : String) : Array(BurlRecipe::Problem)
  BurlRecipe::Parser.note(text).problems
end

private def fixed(text : String) : String
  BurlRecipe::Fix.note(text)
end

# The words of a text, sorted: a fix may move and indent them, never
# change, add or drop one.
private def words(text : String) : Array(String)
  text.split.sort!
end

# The fixtures the REVIEW measured, one per mark the lane sorted.
FIX_CASES = {
  "the 1.80.2 guide's first recipe, flat" => {
    note("Recipe: Start the day",
      "Doc: Makes today's journal note and moves the home tasks into it.",
      "Make note \"{today}\" under [[Journal]] from template [[Day template]] as today_note",
      "Move open tasks of \"home\" from [[Inbox]] to today_note"),
    note("Recipe: Start the day",
      "  Doc: Makes today's journal note and moves the home tasks into it.",
      "  Make note \"{today}\" under [[Journal]] from template [[Day template]] as today_note",
      "  Move open tasks of \"home\" from [[Inbox]] to today_note"),
  },
  "the 1.80.2 guide's verb, flat" => {
    note("Verb: Tidy {folder: note} for {project: text}",
      "Doc: Files the folder's open tasks.",
      "folder: the note to tidy",
      "project: the project whose tasks move",
      "Move open tasks of project from folder to [[Inbox]]",
      "Archive folder"),
    note("Verb: Tidy {folder: note} for {project: text}",
      "  Doc: Files the folder's open tasks.",
      "  folder: the note to tidy",
      "  project: the project whose tasks move",
      "  Move open tasks of project from folder to [[Inbox]]",
      "  Archive folder"),
  },
  "lines deeper and shallower than the block's depth" => {
    note("Recipe: Mixed", "  Archive [[Old]]", "Archive [[Inbox]]", "    Archive [[Shots]]"),
    note("Recipe: Mixed", "  Archive [[Old]]", "  Archive [[Inbox]]", "  Archive [[Shots]]"),
  },
  "a block whose depth is four" => {
    note("Recipe: Deep", "    Archive [[Old]]", "Archive [[Inbox]]", "  Archive [[Shots]]"),
    note("Recipe: Deep", "    Archive [[Old]]", "    Archive [[Inbox]]", "    Archive [[Shots]]"),
  },
  "meta lines after a step, moved up in their order" => {
    note("Recipe: Late meta", "  Archive [[Old]]", "  Schedule: every day at 07:00", "  Doc: says things"),
    note("Recipe: Late meta", "  Schedule: every day at 07:00", "  Doc: says things", "  Archive [[Old]]"),
  },
  "a meta line moved up under the meta already there" => {
    note("Recipe: R", "  Doc: d", "", "  Archive [[A]]", "  Schedule: every day at 07:00"),
    note("Recipe: R", "  Doc: d", "  Schedule: every day at 07:00", "", "  Archive [[A]]"),
  },
  "a header with space before it" => {
    note("  Recipe: Spaced", "  Archive [[Old]]"),
    note("Recipe: Spaced", "  Archive [[Old]]"),
  },
  "a flat table under a flat step ending in :" => {
    note("Recipe: Flat table", "Make notes under [[Inbox]] from:", "| title |", "| a |"),
    note("Recipe: Flat table", "  Make notes under [[Inbox]] from:", "    | title |", "    | a |"),
  },
  "a text block level with its step" => {
    note("Recipe: R", "  Make notes from:", "  \"\"\"", "  body", "", "    kept deeper", "  \"\"\"", "  Archive [[A]]"),
    note("Recipe: R", "  Make notes from:", "    \"\"\"", "    body", "", "      kept deeper", "    \"\"\"", "  Archive [[A]]"),
  },
  "a misindented line in a verb after a fixed one" => {
    note("Recipe: A", "  Archive [[A]]", "", "Verb: Tidy {x: note}", "Doc: d", "x: it", "Archive x"),
    note("Recipe: A", "  Archive [[A]]", "", "Verb: Tidy {x: note}", "  Doc: d", "  x: it", "  Archive x"),
  },
}

# Marks with no single answer: the text comes back as it was.
NO_FIX_CASES = {
  "an unclosed text block"                       => note("Recipe: Open block", "  Make notes from:", "    \"\"\"", "    body", "  Archive [[Old]]"),
  "table rows deeper under a step with no :"     => note("Recipe: Deep table", "  Archive [[Old]]", "    | title |", "    | a |"),
  "a tab-indented line"                          => note("Recipe: Tabs", "\tArchive [[Old]]", "  Archive [[Inbox]]"),
  "a misspelled header at the start of its line" => note("Recipe: Tidy", "  Archive [[Old]]", "Scenario: Morning"),
  "a second Recipe: with space before it"        => note("Recipe: A", "  Archive [[A]]", " Recipe: B", "  Archive [[B]]"),
  "a step ending in : with nothing under it"     => note("Recipe: R", "Archive [[A]]:"),
  "a ragged table row"                           => note("Recipe: R", "  Make notes from:", "    | a | b |", "    | c |"),
  "an unclosed text block level with its step"   => note("Recipe: R", "  Make notes from:", "  \"\"\"", "  body"),
  "a verb pattern starting with Then, spaced"    => note(" Verb: Then tidy {x: note}", "  Doc: d", "  x: it"),
  "a clean recipe"                               => note("Recipe: R", "  Doc: d", "  Archive [[A]]"),
  "a header with a tab before it"                => note("\tRecipe: R", "  Archive [[A]]"),
  "a table row under its step indented by a tab" => note("Recipe: R", "  Make notes from:", "\t| title |"),
}

describe BurlRecipe::Fix do
  FIX_CASES.each do |name, (before, after)|
    it "fixes #{name}" do
      fixed(before).should eq after
    end

    it "leaves no fixable mark, and changes no word, for #{name}" do
      problems(after).compact_map(&.fix).should be_empty
      words(fixed(before)).should eq words(before)
    end

    it "fixes #{name} once: fixing the fixed text changes nothing" do
      fixed(fixed(before)).should eq fixed(before)
    end
  end

  NO_FIX_CASES.each do |name, text|
    it "offers no fix for #{name}" do
      problems(text).compact_map(&.fix).should be_empty
      fixed(text).should eq text
    end
  end

  describe "the mark's own fix" do
    it "indents a flat line to the block's depth, two spaces when no line is indented" do
      p = problems(note("Recipe: R", "Archive [[A]]")).first
      p.fix.should eq BurlRecipe::Edit.new(2, ["  Archive [[A]]"])
    end

    it "indents to the depth a later line sets" do
      ps = problems(note("Recipe: R", "Archive [[A]]", "   Archive [[B]]"))
      ps.first.fix.should eq BurlRecipe::Edit.new(2, ["   Archive [[A]]"])
    end

    it "moves a meta line up past the steps, which keep their order" do
      p = problems(note("Recipe: R", "  Archive [[A]]", "  Archive [[B]]", "  Doc: d")).first
      p.fix.should eq BurlRecipe::Edit.new(2, ["  Doc: d", "  Archive [[A]]", "  Archive [[B]]"])
    end

    it "removes the space before a header" do
      p = problems(note("   Verb: Tidy {x: note}", "  Doc: d", "  x: it")).first
      p.fix.should eq BurlRecipe::Edit.new(1, ["Verb: Tidy {x: note}"])
    end

    it "pushes a table under its step, marked on the step's line" do
      p = problems(note("Recipe: R", "  Make notes from:", "  | title |", "  | a |", "  Archive [[A]]")).first
      p.line.should eq 2
      p.fix.should eq BurlRecipe::Edit.new(3, ["    | title |", "    | a |"])
    end

    it "keeps a fix off the lines of a text block another mark's fix moves" do
      ps = problems(note("Recipe: R", "  Make notes from:", "  \"\"\"", "    kept deeper", "  \"\"\""))
      ps.map { |p| {p.line, !p.fix.nil?} }.should eq [{2, true}, {4, false}]
    end

    it "keeps a fix off every mark on a line that has a mark with none" do
      ps = problems(note("Recipe: Tidy", "  Archive [[Old]]", "Scenario: Morning"))
      ps.map(&.line).should eq [3, 3]
      ps.compact_map(&.fix).should be_empty
    end

    it "keeps the fix on a line next to a line whose mark has none" do
      ps = problems(note("Recipe: Tidy the inbox", "  Archive [[Second root note]]:", "Rename [[Second root note]] to \"Old\""))
      ps.map { |p| {p.line, !p.fix.nil?} }.should eq [{2, false}, {3, true}]
    end
  end

  describe ".apply" do
    it "applies one edit and leaves every other line, and the line count, alone" do
      text = note("Recipe: R", "Archive [[A]]", "Archive [[B]]", "")
      edit = problems(text).first.fix.not_nil!
      BurlRecipe::Fix.apply(text, [edit]).should eq note("Recipe: R", "  Archive [[A]]", "Archive [[B]]", "")
    end

    it "applies the first of two edits that touch one line, and not the second" do
      text = note("a", "b", "c")
      edits = [BurlRecipe::Edit.new(2, ["B", "C"]), BurlRecipe::Edit.new(3, ["X"])]
      BurlRecipe::Fix.apply(text, edits).should eq note("a", "B", "C")
    end

    it "leaves an edit alone when its lines are past the end" do
      BurlRecipe::Fix.apply("a", [BurlRecipe::Edit.new(2, ["b"])]).should eq "a"
    end
  end

  describe ".markdown" do
    it "fixes a ```recipe fence in place, numbered as the note, and leaves the prose" do
      body = note("# Day", "Make notes from:", "", "```recipe", "Make notes under [[Inbox]] from:", "| title |", "```", "| prose |")
      BurlRecipe::Fix.markdown(body).should eq note("# Day", "Make notes from:", "", "```recipe",
        "Make notes under [[Inbox]] from:", "  | title |", "```", "| prose |")
    end

    it "leaves a body with no fence as it was" do
      BurlRecipe::Fix.markdown("Recipe: R\nArchive [[A]]").should eq "Recipe: R\nArchive [[A]]"
    end
  end
end

require "./spec_helper"

# ADR-0064's grammar is normative, and this spec is what keeps the parser
# and the record from drifting apart (ruling 12). It reads the record
# itself, not a copy: every indented code block whose first line starts
# with a header is a recipe note, and every other recipe example in it
# (a step with its table) is read as a fence's steps. Both must parse
# with no problem.
ADR_0064 = File.join(__DIR__, "..", "..", "docs", "adr",
  "0064-a-recipe-note-is-a-module-of-steps-over-named-data-sets.md")

# The four-space code blocks of a markdown file, dedented, each with the
# line it starts on.
def code_blocks(path : String) : Array({Int32, Array(String)})
  blocks = [] of {Int32, Array(String)}
  current = nil.as({Int32, Array(String)}?)
  File.read_lines(path).each_with_index do |line, i|
    if line.starts_with?("    ") || (current && line.strip.empty?)
      current ||= {i + 1, [] of String}
      current[1] << (line.strip.empty? ? "" : line[4..])
    elsif c = current
      blocks << c
      current = nil
    end
  end
  current.try { |c| blocks << c }
  blocks.map { |start, lines| {start, lines.reverse.skip_while(&.empty?).reverse} }
end

# Code blocks that are recipe text: not the grammar's own EBNF and not
# the Crystal sketch of the host interface.
def recipe_blocks(path : String) : Array({Int32, Array(String)})
  code_blocks(path).reject do |_, lines|
    first = lines.first? || ""
    first.starts_with?("module ") || first.includes?(" = ")
  end
end

describe "ADR-0064's examples" do
  it "finds the examples it is meant to check" do
    recipe_blocks(ADR_0064).size.should eq 4
  end

  recipe_blocks(ADR_0064).each do |start, lines|
    it "parses the example at line #{start} with no problem" do
      text = lines.join('\n')
      m = if BurlRecipe::Parser.header_of(lines.first.strip)
            BurlRecipe::Parser.note(text)
          else
            BurlRecipe::Parser.fence(lines, 1)
          end
      m.problems.map { |p| "line #{p.line}: #{p.message}" }.should eq [] of String
      m.blocks.should_not be_empty
    end
  end
end

# The recipes guide shows people what to type, so every recipe in it
# must read with no mark.
GUIDE = File.join(__DIR__, "..", "..", "docs", "guide", "recipes.md")

describe "the recipes guide's examples" do
  it "finds the examples it is meant to check" do
    recipe_blocks(GUIDE).size.should eq 38
  end

  recipe_blocks(GUIDE).each do |start, lines|
    it "parses the example at line #{start} with no problem" do
      m = BurlRecipe::Parser.note(lines.join('\n'))
      m.problems.map { |p| "line #{p.line}: #{p.message}" }.should eq [] of String
    end
  end
end

# The guide's table of contents is kept by itself: it watches the note it
# lists.
describe "the recipes guide's contents recipe" do
  it "has a Trigger line for the note whose pages it lists" do
    block = recipe_blocks(GUIDE).map { |_, lines| lines }.find! { |lines| lines.first.includes?("Contents of the projects") }
    note = BurlRecipe::Parser.note(block.join('\n'))
    BurlRecipe::Trigger.ref_of(note).try(&.target).should eq("Projects")
  end
end

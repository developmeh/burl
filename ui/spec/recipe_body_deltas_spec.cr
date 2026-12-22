require "./spec_helper"
require "./support/app_helpers"

# Plan 430, RL8 unit 4b2 (burl-coordinator, 2026-12-20): burl's own `Move
# open tasks of` rewrites each body once per task it moves, and its preview
# and THIS STEP'S CHANGE say each note's body once, with the lines added up,
# so it reads as the one step task.move was: "would rewrite the body of
# Inbox (+0 -2 lines)", not one line per task.
private def bd_body(note : Int64, before : String, after : String) : Burl::Verbs::Change
  Burl::Verbs::Change.new(note, "body", before, after)
end

# How many lines of `before` a diff keeps in `after`: the longest run they
# have in common, by the table of every pair.
private def bd_kept(before : Array(String), after : Array(String)) : Int32
  above = Array.new(after.size + 1, 0)
  before.each do |line|
    row = [0]
    after.each_with_index { |other, k| row << (line == other ? above[k] + 1 : Math.max(above[k + 1], row[k])) }
    above = row
  end
  above.last
end

describe "a body rewritten more than once in one step (RL8 unit 4b2)" do
  # Predicted: one change's lines, as recipe_line_delta has always counted
  # them: the line added, none removed.
  it "counts one change's lines added and removed" do
    Burl::UI::App.line_delta(bd_body(2_i64, "Walk +health", "Walk +health\nBuy stamps +home")).should eq({1, 0})
  end

  # Predicted: two tasks moved one at a time from note 1 to note 2 add up
  # to task.move's own count: -2 from the source and +2 to the target, each
  # note once, whichever order the changes came in.
  it "adds up each note's body changes" do
    changes = [
      bd_body(1_i64, "Buy stamps +home\nCall plumber +home\nRead a book +fun", "Call plumber +home\nRead a book +fun"),
      bd_body(2_i64, "Walk +health", "Walk +health\nBuy stamps +home"),
      bd_body(1_i64, "Call plumber +home\nRead a book +fun", "Read a book +fun"),
      bd_body(2_i64, "Walk +health\nBuy stamps +home", "Walk +health\nBuy stamps +home\nCall plumber +home"),
    ]
    Burl::UI::App.body_deltas(changes).should eq({1_i64 => {0, 2}, 2_i64 => {2, 0}})
  end

  # Predicted: a step that writes lines gives the lines that differ and no
  # whole body, and they count the same (note 2897 unit 2).
  it "counts a change given as its lines" do
    runs = [BurlRecipe::LineRun.new(0, ["Old"], [] of String), BurlRecipe::LineRun.new(4, ["a"], ["b", "c"])]
    change = Burl::Verbs::Change.new(1_i64, "body", nil, nil, runs: runs)
    Burl::UI::App.line_delta(change).should eq({2, 2})
  end

  # Predicted: a line that left one place and came in another is one removed
  # and one added, and a line in a run on both sides is not counted.
  it "counts each place of a change given as its lines by itself" do
    runs = [BurlRecipe::LineRun.new(0, ["a"], [] of String), BurlRecipe::LineRun.new(3, ["b", "c"], ["b", "a"])]
    change = Burl::Verbs::Change.new(1_i64, "body", nil, nil, runs: runs)
    Burl::UI::App.line_delta(change).should eq({1, 2})
  end

  # Predicted: a change that is no body's is not counted.
  it "leaves out changes that are not a body's" do
    changes = [Burl::Verbs::Change.new(3_i64, "title", "Old", "New"), bd_body(1_i64, "a\nb", "a")]
    Burl::UI::App.body_deltas(changes).should eq({1_i64 => {0, 1}})
  end

  # Predicted: the lines are compared in order, as a person reads a diff:
  # blank lines and lines that are there twice count, a line put elsewhere is
  # one removed and one added, and an empty body has no line.
  {"a blank line taken out"      => {"a\n\nb\n\nc", "a\nb\n\nc", {0, 1}},
   "a section with its blanks"   => {"## One\n\nred\n\n## Two\n\nblue", "## Two\n\nblue", {0, 4}},
   "one of two lines the same"   => {"milk\nmilk\neggs", "milk\neggs", {0, 1}},
   "a third line the same"       => {"milk\nmilk", "milk\nmilk\nmilk", {1, 0}},
   "a line moved down"           => {"a\nb\nc", "b\nc\na", {1, 1}},
   "the only line taken out"     => {"a", "", {0, 1}},
   "a line put in an empty body" => {"", "a", {1, 0}},
   "a line changed"              => {"a\nb\nc", "a\nB\nc", {1, 1}},
   "nothing changed"             => {"a\n\na", "a\n\na", {0, 0}}}.each do |what, (before, after, delta)|
    it "counts #{what}" do
      Burl::UI::App.line_delta(bd_body(1_i64, before, after)).should eq delta
    end
  end

  # Predicted: the counts the textbook table gives, also past 64 and 128
  # lines, where the count goes on in a next word.
  it "counts as a diff of the lines does, for any two bodies" do
    random = Random.new(430)
    {3, 20, 63, 64, 65, 130, 200}.each do |most|
      12.times do
        before, after = {0, 1}.map { Array.new(random.rand(1..most)) { {"", "a", "b", "c", "d", "e"}.sample(random) } }
        next if before == [""] || after == [""]
        kept = bd_kept(before, after)
        Burl::UI::App.line_delta(bd_body(1_i64, before.join('\n'), after.join('\n')))
          .should eq({after.size - kept, before.size - kept})
      end
    end
  end
end

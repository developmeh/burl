require "./spec_helper"

# Plan 430, RL8 unit 4b2 (burl-coordinator, 2026-12-20): burl's own `Move
# open tasks of` rewrites each body once per task it moves, and its preview
# and THIS STEP'S CHANGE say each note's body once, with the lines added up,
# so it reads as the one step task.move was: "would rewrite the body of
# Inbox (+0 -2 lines)", not one line per task.
private def bd_body(note : Int64, before : String, after : String) : Burl::Verbs::Change
  Burl::Verbs::Change.new(note, "body", before, after)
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

  # Predicted: a change that is no body's is not counted.
  it "leaves out changes that are not a body's" do
    changes = [Burl::Verbs::Change.new(3_i64, "title", "Old", "New"), bd_body(1_i64, "a\nb", "a")]
    Burl::UI::App.body_deltas(changes).should eq({1_i64 => {0, 1}})
  end
end

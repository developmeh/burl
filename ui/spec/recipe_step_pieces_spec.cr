require "./spec_helper"

# Plan 430, RL8 unit 4b1 (burl-coordinator, 2026-12-20): a STEPS line wider
# than its column wraps under its own indent, rather than running into the
# right column, as burl's own Make note's clause lines did in
# rl8-own-step-into-rows; a line that fits is drawn as it always was. A
# stand-in width, 10 px a character, keeps the arithmetic in view.
private def sp_pieces(text : String, room : Int32) : Array({String, Int32})
  Burl::UI::App.step_pieces(text, room) { |t| t.size * 10 }
end

describe "a STEPS line in the RUN panel (RL8 unit 4b1)" do
  # Predicted: one piece, the whole line with its indent spaces, at 0: the
  # same text at the same x as before the rule.
  it "draws a line that fits as it always was" do
    sp_pieces("    burl's own, read-only", 250).should eq([{"    burl's own, read-only", 0}])
    sp_pieces("ok  line 3  Rename  written", 270).should eq([{"ok  line 3  Rename  written", 0}])
  end

  # Predicted: the 4-space indent is 40 px, so each piece has 200 px, 20
  # characters, and starts at 40, under the line's first word.
  it "wraps a line wider than the column under its own indent" do
    sp_pieces("    Make note title under parent with row", 240).should eq([
      {"Make note title", 40},
      {"under parent with", 40},
      {"row", 40},
    ])
  end

  # Predicted: a word wider than the room is not split; it takes a piece of
  # its own, as the detail column's wrap does.
  it "keeps a word wider than the room whole" do
    sp_pieces("  a Decomposeeverything b", 100).should eq([
      {"a", 20},
      {"Decomposeeverything", 20},
      {"b", 20},
    ])
  end
end

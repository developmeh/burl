require "./spec_helper"
require "raylib-widgets/text_editor"
require "../src/burl_ui/body_selection"

# The column arithmetic behind the body pane's selection band (ticket
# #82). Every case here is a boundary the render scenarios can only
# assert as "the picture has not changed": the one that crosses a soft
# wrap, the one that lands exactly on a wrap, and the selected newline
# that has no glyphs to measure.

private def wl(row, start_col, text)
  RaylibWidgets::TextEditor::WrappedLine.new(row, start_col, text)
end

private def pos(row, col)
  RaylibWidgets::TextEditor::Pos.new(row, col)
end

private def band(wl, from, to, last_segment = true)
  Burl::UI::BodySelection.band(wl, from, to, last_segment)
end

describe Burl::UI::BodySelection do
  it "covers the columns between the two ends on a single row" do
    band(wl(0, 0, "alpha beta"), pos(0, 2), pos(0, 6)).should eq({2, 6, false})
  end

  it "answers nil for a row the selection does not reach" do
    line = wl(1, 0, "beta")
    band(line, pos(2, 0), pos(2, 3)).should be_nil
    band(line, pos(0, 0), pos(0, 3)).should be_nil
  end

  it "clips a multi-line selection to each row it passes through" do
    first = wl(0, 0, "alpha")
    middle = wl(1, 0, "beta")
    last = wl(2, 0, "gamma")
    from = pos(0, 2)
    to = pos(2, 3)

    # The first row runs from the start of the selection to its own end,
    # plus the newline; the middle row is entirely inside it, newline
    # included; the last stops where the selection does.
    band(first, from, to).should eq({2, 5, true})
    band(middle, from, to).should eq({0, 4, true})
    band(last, from, to).should eq({0, 3, false})
  end

  it "marks a selected newline on an empty line, which has no width of its own" do
    # The case the eol flag exists for: without it this is a zero-width
    # band, so a blank line reads as a hole in the selection.
    band(wl(1, 0, ""), pos(0, 0), pos(2, 2)).should eq({0, 0, true})
  end

  # --- soft wrap ---------------------------------------------------
  #
  # `TextEditor#wrapped_lines` tiles a logical row exactly, so segment
  # two's `start_col` is segment one's end -- which is why the columns
  # below are relative to each segment rather than to the line.

  it "splits a selection that crosses a soft wrap into one band per segment" do
    editor = RaylibWidgets::TextEditor.new("the quick brown fox jumps over it")
    wrapped = editor.wrapped_lines(16)
    wrapped.size.should eq 3
    from = pos(0, 4)  # inside "quick", on the first segment
    to = pos(0, 24)   # inside "jumps", on the second

    first = band(wrapped[0], from, to, last_segment: false)
    second = band(wrapped[1], from, to, last_segment: false)
    third = band(wrapped[2], from, to, last_segment: true)

    first.should eq({4, wrapped[0].text.size, false})
    second.should eq({0, 24 - wrapped[1].start_col, false})
    third.should be_nil
  end

  it "does not mark a newline at a soft wrap, which has none" do
    editor = RaylibWidgets::TextEditor.new("the quick brown fox jumps over it")
    wrapped = editor.wrapped_lines(16)
    # A selection running past the end of the *line*, so every segment
    # of it is fully covered -- only the last may carry the newline.
    from = pos(0, 0)
    to = pos(1, 0)
    band(wrapped[0], from, to, last_segment: false).should eq({0, wrapped[0].text.size, false})
    band(wrapped[2], from, to, last_segment: true).should eq({0, wrapped[2].text.size, true})
  end

  it "draws no band on the segment a selection edge merely touches the end of" do
    # The tie `TextEditor#visual_index_of` breaks toward the later
    # segment: a position at segment one's end column and segment two's
    # start column is one position, the caret is drawn on segment two,
    # and a zero-width band on segment one would be a mark on the row
    # above the caret.
    editor = RaylibWidgets::TextEditor.new("the quick brown fox jumps over it")
    wrapped = editor.wrapped_lines(16)
    edge = wrapped[1].start_col
    band(wrapped[0], pos(0, edge), pos(0, edge + 3), last_segment: false).should be_nil
    band(wrapped[1], pos(0, edge), pos(0, edge + 3), last_segment: false).should eq({0, 3, false})
  end
end

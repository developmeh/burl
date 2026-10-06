require "./spec_helper"
require "../src/burl_ui/row_extent"

# The width the wrapper counts for a row (lane-wrapdrop, plan note 188's
# backlog). The metrics are made up and shaped like the real ones: at
# burl's default size a space advances 4.5px and `App#measure_text`
# reports 4, because 4.5 rounds half to even -- the half pixel per gap
# that let a row be drawn past the pane.
private PEN = {' ' => 4.5_f32}

private def pen(text : String) : Float32
  text.chars.sum(0_f32) { |c| PEN[c]? || 9.0_f32 }
end

# `App#measure_text`'s shape: the whole run's advance, rounded.
private def measure(text : String) : Int32
  pen(text).round.to_i
end

private alias Row = Burl::UI::RowExtent(Symbol)

private def add(row : Row, text : String, style : Symbol) : Row
  row.add(text, style, row.style == style, pen(text)) { |t, _| measure(t) }
end

describe Burl::UI::RowExtent do
  it "counts a run that is still open at its unrounded advance" do
    row = add(add(add(Row.new, "ab", :prose), " ", :prose), "cd", :prose)
    row.width.should eq 40.5_f32
  end

  it "counts a run that has ended at the width placement gives it" do
    # `x` and ` ` are one run (9 + 4.5), closed at measure's 14 -- not
    # at 13.5 -- when the link begins, because that is how far
    # `#place_structured` moves the pen past it.
    row = add(add(add(Row.new, "x", :prose), " ", :prose), "y", :link)
    row.closed.should eq 14
    row.width.should eq 23.0_f32
  end

  it "is wider than the sum of rounded words and spaces, by half a pixel a gap" do
    # The bug, in miniature: seventeen words and sixteen spaces. The old
    # wrapper said 16 * 4 + 17 * 9 = 217; the row is drawn 225 wide.
    row = Row.new
    17.times do |i|
      row = add(row, " ", :prose) unless i.zero?
      row = add(row, "w", :prose)
    end
    old_sum = 16 * measure(" ") + 17 * measure("w")
    old_sum.should eq 217
    row.width.should eq 225.0_f32
  end

  it "makes a box a run of its own, closing the run before it" do
    row = add(Row.new, "ab", :prose).add_box(30) { |t, _| measure(t) }
    row.closed.should eq 48
    row.width.should eq 48.0_f32
    add(row, "c", :prose).width.should eq 57.0_f32
  end

  it "starts empty" do
    Row.new.width.should eq 0.0_f32
  end
end

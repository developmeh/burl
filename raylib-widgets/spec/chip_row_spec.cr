require "./spec_helper"
require "../src/raylib-widgets/chip_row"

# Every chip this suite places is recorded as `{index, x, row, width}`,
# because the property under test is that one walk produces *both* the
# drawing and the hit test -- so the assertions are about the tuple a
# caller would draw with and click against, not about a count.
private def place(widths : Array(Int32), available : Int32,
                  gap : Int32 = 4, max_rows : Int32 = 3)
  placed = [] of {Int32, Int32, Int32, Int32}
  result = RaylibWidgets::ChipRow.layout(widths, available, gap, max_rows) do |i, x, row, w|
    placed << {i, x, row, w}
  end
  {placed, result}
end

describe RaylibWidgets::ChipRow do
  it "places chips left to right on one row while they fit" do
    placed, result = place([20, 30, 25], available: 200)
    placed.should eq([{0, 0, 0, 20}, {1, 24, 0, 30}, {2, 58, 0, 25}])
    result.rows.should eq(1)
    result.placed.should eq(3)
    result.dropped.should eq(0)
    result.dropped?.should be_false
  end

  it "counts the gap between chips and not after the last one" do
    # Three 10px chips with a 5px gap end at 10+5+10+5+10 = 40, so a
    # 40px width holds all three and a 39px one does not.
    placed, _ = place([10, 10, 10], available: 40, gap: 5)
    placed.map { |c| c[2] }.should eq([0, 0, 0])
    wrapped, _ = place([10, 10, 10], available: 39, gap: 5)
    wrapped.map { |c| c[2] }.should eq([0, 0, 1])
  end

  it "wraps to the next row when the next chip would cross the width" do
    placed, result = place([60, 60, 60], available: 130)
    placed.should eq([{0, 0, 0, 60}, {1, 64, 0, 60}, {2, 0, 1, 60}])
    result.rows.should eq(2)
    result.dropped.should eq(0)
  end

  it "restarts each wrapped row at x = 0" do
    placed, _ = place([50, 50, 50, 50], available: 100, gap: 0)
    placed.map { |c| {c[1], c[2]} }.should eq([{0, 0}, {50, 0}, {0, 1}, {50, 1}])
  end

  it "stops at the row cap and reports what it dropped" do
    # Two per row at this width, so a cap of two rows holds four of six.
    placed, result = place([40, 40, 40, 40, 40, 40], available: 90, max_rows: 2)
    placed.map { |c| c[0] }.should eq([0, 1, 2, 3])
    result.rows.should eq(2)
    result.placed.should eq(4)
    result.dropped.should eq(2)
    result.dropped?.should be_true
  end

  it "counts rows from the chips it placed, not from the cursor that stopped" do
    # The chip that does not fit is the one that would have opened row 2,
    # so the walk breaks with its cursor already on a row nothing was
    # drawn into. `rows` must still be 2.
    _, result = place([40, 40, 40], available: 45, max_rows: 2)
    result.rows.should eq(2)
    result.placed.should eq(2)
  end

  it "reports one row for an empty list" do
    placed, result = place([] of Int32, available: 200)
    placed.should be_empty
    result.rows.should eq(1)
    result.placed.should eq(0)
    result.dropped.should eq(0)
  end

  it "places a chip wider than the whole width anyway, overhanging" do
    # The case nobody thinks to try: one chip that cannot fit at all.
    # It is placed at the start of its row rather than dropped, and the
    # caller can see the overhang in the `x + width` it was handed.
    placed, result = place([500], available: 100)
    placed.should eq([{0, 0, 0, 500}])
    result.rows.should eq(1)
    result.dropped.should eq(0)
  end

  it "gives an oversized chip its own row rather than sharing one" do
    placed, result = place([30, 500, 30], available: 100)
    placed.should eq([{0, 0, 0, 30}, {1, 0, 1, 500}, {2, 0, 2, 30}])
    result.rows.should eq(3)
  end

  it "never wraps a chip that is already at the left edge" do
    # Wrapping the first chip on a row would put it back where it is, so
    # the `x > 0` half of the test is what stops an infinite descent
    # through the rows -- with a cap of one, an unfittable chip is still
    # placed rather than dropped.
    placed, result = place([500, 500], available: 10, max_rows: 1)
    placed.should eq([{0, 0, 0, 500}])
    result.rows.should eq(1)
    result.dropped.should eq(1)
  end

  it "places nothing when it is given no rows to place into" do
    placed, result = place([20, 20], available: 200, max_rows: 0)
    placed.should be_empty
    result.rows.should eq(1)
    result.placed.should eq(0)
    result.dropped.should eq(2)
  end

  it "places a zero-width chip like any other" do
    placed, _ = place([0, 20], available: 200, gap: 4)
    placed.should eq([{0, 0, 0, 0}, {1, 4, 0, 20}])
  end

  it "measures without positions, and agrees with the walk that has them" do
    widths = [40, 40, 40, 40, 40]
    _, walked = place(widths, available: 90, gap: 4, max_rows: 2)
    measured = RaylibWidgets::ChipRow.measure(widths, 90, 4, 2)
    measured.should eq(walked)
  end

  it "yields an index into the caller's own list" do
    # The widget is deliberately not generic over an item type it would
    # only hand back untouched -- the caller looks its own item up.
    labels = %w[all family phone burl]
    seen = [] of String
    RaylibWidgets::ChipRow.layout([30, 30, 30, 30], 200, 4, 3) do |i, _x, _row, _w|
      seen << labels[i]
    end
    seen.should eq(labels)
  end
end

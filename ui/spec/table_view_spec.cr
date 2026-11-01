require "./spec_helper"
require "../src/burl_ui/table_view"

# Plan 1009, TABLE-VIEW: which rows a sorted, filtered table draws, and
# in what order. The note's bytes staying unchanged is asserted through
# the app in `table_view_app_spec.cr`.
private alias TV = Burl::UI::TableView

# Frame T1's table, body rows only: Version, Status, Owner, Due.
private TV_ROWS = [
  ["v1.69.0", "open", "burl-fb", "2026-11-07"],
  ["v1.68.1", "done", "Paul", "2026-11-01"],
  ["tables", "open", "lane-tbl", "2026-11-14"],
  ["boards", "blocked", "lane-brd", "2026-11-21"],
]

describe Burl::UI::TableView do
  describe ".draw_order" do
    it "draws the row [ + row ] added last, whatever the sort and filter say" do
      rows = TV_ROWS + [["", "", "", ""]]
      state = TV::State.new(TV::Sort.new(3, TV::Direction::Rising), "open")
      TV.draw_order(rows, state, 4).should eq([0, 2, 4])
      TV.draw_order(rows, TV::State.new(TV::Sort.new(3, TV::Direction::Falling)), 4).should eq([3, 2, 0, 1, 4])
    end

    it "is .order with no row pinned, or one out of range" do
      state = TV::State.new(filter: "open")
      TV.draw_order(TV_ROWS, state, nil).should eq([0, 2])
      TV.draw_order(TV_ROWS, state, 9).should eq([0, 2])
    end
  end

  describe ".body_cells" do
    it "reads each body row's source cells off its line, leaving the header out" do
      body = "| A | B |\n| --- | --- |\n| **x** | y \\| z |\n| 1 |"
      table = Burl::UI::Markdown.tables(Burl::UI::Markdown.parse(body)).first
      TV.body_cells(body.split('\n'), table).should eq([["**x**", "y \\| z"], ["1"]])
    end
  end

  describe ".drop_line" do
    # Body rows on lines 4-7, drawn in the note's order.
    drawn = [4, 5, 6, 7]

    it "moves a row up to the first slot, and down to the last" do
      TV.drop_line(drawn, 6, 0).should eq(4)
      TV.drop_line(drawn, 4, 4).should eq(7)
    end

    it "moves a row between two others, ending where the drawing showed it" do
      TV.drop_line(drawn, 7, 1).should eq(5)
      TV.drop_line(drawn, 4, 3).should eq(6)
    end

    it "changes nothing for a drop on either side of the row itself" do
      TV.drop_line(drawn, 5, 1).should be_nil
      TV.drop_line(drawn, 5, 2).should be_nil
    end

    it "lands right after the drawn row above, past no hidden row it need not" do
      # Filtered: line 5 is hidden.
      TV.drop_line([4, 6], 4, 2).should eq(6) # after 6; 5 stays between
      TV.drop_line([4, 6], 6, 0).should eq(4) # before 4; 5 stays after
    end

    it "refuses a row that is not drawn or a slot out of range" do
      TV.drop_line(drawn, 9, 0).should be_nil
      TV.drop_line(drawn, 4, 5).should be_nil
      TV.drop_line(drawn, 4, -1).should be_nil
    end
  end

  describe ".step" do
    it "walks forward across a row end and back" do
      TV.step([0, 1, 2], 2, 0, 1, 1) { true }.should eq({1, 0})
      TV.step([0, 1, 2], 2, 1, 0, -1) { true }.should eq({0, 1})
    end

    it "stops at the two ends of the table rather than wrapping" do
      TV.step([0, 1, 2], 2, 2, 1, 1) { true }.should be_nil
      TV.step([0, 1, 2], 2, 0, 0, -1) { true }.should be_nil
    end

    it "steps over a cell the block refuses, as a padded cell is" do
      padded = ->(r : Int32, k : Int32) { !(r == 1 && k > 0) }
      TV.step([0, 1, 2], 3, 1, 0, 1) { |r, k| padded.call(r, k) }.should eq({2, 0})
      TV.step([0, 1, 2], 3, 2, 0, -1) { |r, k| padded.call(r, k) }.should eq({1, 0})
    end

    it "walks the rows in the order they are drawn" do
      drawn = [0, 3, 1]
      TV.step(drawn, 2, 3, 1, 1) { true }.should eq({1, 0})
      TV.step(drawn, 2, 0, 1, 1) { true }.should eq({3, 0})
      TV.step(drawn, 2, 1, 1, 1) { true }.should be_nil
    end

    it "is nil from a row that is not drawn" do
      TV.step([0, 2], 2, 1, 0, 1) { true }.should be_nil
    end
  end

  describe ".toggle" do
    rising = TV::Sort.new(3, TV::Direction::Rising)
    falling = TV::Sort.new(3, TV::Direction::Falling)

    it "sorts the way the clicked control points" do
      TV.toggle(nil, 3, TV::Direction::Rising).should eq(rising)
      TV.toggle(nil, 3, TV::Direction::Falling).should eq(falling)
    end

    it "goes back to the note's order on a click on the lit control" do
      TV.toggle(rising, 3, TV::Direction::Rising).should be_nil
      TV.toggle(falling, 3, TV::Direction::Falling).should be_nil
    end

    it "turns a column the other way on its other control" do
      TV.toggle(rising, 3, TV::Direction::Falling).should eq(falling)
    end

    it "replaces the sort on another column's control" do
      TV.toggle(falling, 1, TV::Direction::Rising).should eq(TV::Sort.new(1, TV::Direction::Rising))
    end
  end

  describe ".order" do
    it "keeps the note's order with no sort and no filter" do
      TV.order(TV_ROWS, TV::State.new).should eq([0, 1, 2, 3])
    end

    it "is frame T2: filtered to open and sorted by Due rising" do
      state = TV::State.new(TV::Sort.new(3, TV::Direction::Rising), "open")
      TV.order(TV_ROWS, state).should eq([0, 2])
    end

    it "sorts by Due falling" do
      state = TV::State.new(TV::Sort.new(3, TV::Direction::Falling))
      TV.order(TV_ROWS, state).should eq([3, 2, 0, 1])
    end

    it "filters on any cell, ignoring case and surrounding space" do
      TV.order(TV_ROWS, TV::State.new(filter: "  PAUL ")).should eq([1])
      TV.order(TV_ROWS, TV::State.new(filter: "lane-")).should eq([2, 3])
    end

    it "hides every row when nothing matches" do
      TV.order(TV_ROWS, TV::State.new(filter: "nowhere")).should be_empty
    end

    it "keeps the note's order between rows that compare equal" do
      state = TV::State.new(TV::Sort.new(1, TV::Direction::Rising))
      TV.order(TV_ROWS, state).should eq([3, 1, 0, 2])
    end

    it "treats a cell missing from a short row as empty" do
      rows = [["b", "2"], ["a"], ["c", "1"]]
      TV.order(rows, TV::State.new(TV::Sort.new(1, TV::Direction::Rising))).should eq([2, 0, 1])
    end
  end

  describe ".compare" do
    it "compares two numbers as numbers" do
      TV.compare("9", "10", TV::Direction::Rising).should be < 0
      TV.compare("-1.5", "0.25", TV::Direction::Rising).should be < 0
    end

    it "compares text as text when either side is not a number" do
      TV.compare("10", "9a", TV::Direction::Rising).should be < 0
      TV.compare("Beta", "alpha", TV::Direction::Rising).should be > 0
    end

    it "orders numbers before text, so a mixed column sorts the same from any starting order" do
      # burl-support's V1: 9 < 10 as numbers, 10 < 1a and 1a < 9 as text
      # was a cycle, and the drawn order depended on the note's.
      cells = ["10", "9", "1a"]
      sort = TV::Sort.new(0, TV::Direction::Rising)
      cells.each_permutation do |perm|
        rows = perm.map { |c| [c] }
        TV.order(rows, TV::State.new(sort)).map { |i| perm[i] }.should eq(["9", "10", "1a"])
      end
      TV.compare("1a", "9", TV::Direction::Rising).should be > 0
      TV.compare("1a", "9", TV::Direction::Falling).should be < 0
    end

    it "puts an empty cell last in both directions" do
      TV.compare("", "a", TV::Direction::Rising).should be > 0
      TV.compare("", "a", TV::Direction::Falling).should be > 0
      TV.compare("a", " ", TV::Direction::Falling).should be < 0
    end
  end

  describe ".strip_text" do
    header = ["Version", "Status", "Owner", "Due"]

    it "is frame T1c's line" do
      TV.strip_text(4, 4, header, nil).should eq("4 rows   -   ^ or v beside a name sorts by it")
    end

    it "is frame T2's line" do
      sort = TV::Sort.new(3, TV::Direction::Rising)
      TV.strip_text(2, 4, header, sort).should eq("2 of 4 rows   -   sorted by Due ^")
    end

    it "says v while falling, and 1 row in the singular" do
      sort = TV::Sort.new(0, TV::Direction::Falling)
      TV.strip_text(1, 1, header, sort).should eq("1 row   -   sorted by Version v")
    end
  end

  describe ".first_row" do
    header = ["Version", "Status", "Owner", "Due"]
    sort = TV::Sort.new(3, TV::Direction::Rising)

    it "keeps the whole text when it fits" do
      TV.first_row(4, 4, header, nil) { true }.should eq("4 rows   -   ^ or v beside a name sorts by it")
      TV.first_row(2, 4, header, sort) { true }.should eq("2 of 4 rows   -   sorted by Due ^")
    end

    it "drops the hint, and then the sort, to the count alone" do
      TV.first_row(4, 4, header, nil) { |t| t.size <= 20 }.should eq("4 rows")
      TV.first_row(2, 4, header, sort) { |t| t.size <= 20 }.should eq("2 of 4 rows")
    end

    it "keeps the count even when nothing fits" do
      TV.first_row(2, 4, header, sort) { false }.should eq("2 of 4 rows")
    end
  end

  it "says how many rows the filter hides, as frame T2 does" do
    TV.hidden_text(2).should eq("2 rows hidden by the filter. The note's text is unchanged.")
    TV.hidden_text(1).should eq("1 row hidden by the filter. The note's text is unchanged.")
  end
end

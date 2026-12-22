require "./spec_helper"

# Plan 2875, slice BADDATE (note 2910): which dates of a todo.txt line are
# marked, where they are in the line, and what is said of each.

private def bd_of(line : String) : Array({String, Int32, Int32})
  Burl::BadDates.of(Todotxt.parse_line(line)).map { |bad| {bad.value, bad.start, bad.stop} }
end

describe Burl::BadDates do
  it "marks any due: value that is not a date, by its columns in the line" do
    bd_of("Pay rent due:2026-02-30 rec:1m").should eq([{"2026-02-30", 13, 23}])
    bd_of("Book flights due:tomorrow @errands").should eq([{"tomorrow", 17, 25}])
    bd_of("due:2026-2-3").should eq([{"2026-2-3", 4, 12}])
  end

  it "marks a t: value only when it has the shape of a date" do
    bd_of("Rest t:2026-02-30").should eq([{"2026-02-30", 7, 17}])
    bd_of("Rest t:30m").should be_empty
  end

  it "marks a creation date that does not exist, after a priority and an indent too" do
    bd_of("2026-13-01 Pay rent").should eq([{"2026-13-01", 0, 10}])
    bd_of("  (A)  2026-13-01 Pay rent due:x").should eq([{"2026-13-01", 7, 17}, {"x", 31, 32}])
  end

  it "marks nothing on a ticked line, indented or not" do
    bd_of("x 2026-02-30 2026-02-31 Pay rent due:2026-02-30 t:2026-02-30").should be_empty
    bd_of("  x 2026-02-30 Pay rent due:tomorrow").should be_empty
  end

  it "marks no date that exists, no count, no date in the words and no second due:" do
    bd_of("2028-02-29 Pay rent due:2028-02-29 t:2026-01-01").should be_empty
    bd_of("Pay rent rec:99999d").should be_empty
    bd_of("Read about 2026-02-30").should be_empty
    bd_of("Pay rent due:2026-02-28 due:2026-02-30").should be_empty
    bd_of("Pay rent due:2026-02-30T10:00").should be_empty
  end

  it "says a date-shaped value is not a date, and of any other that burl cannot read it" do
    said = ->(line : String) { Burl::BadDates.of(Todotxt.parse_line(line)).map(&.message) }
    said.call("Pay due:2026-02-30").should eq(["2026-02-30 is not a date."])
    said.call("Pay due:tomorrow").should eq(["tomorrow is not a date burl can read."])
    said.call("Pay due:2026-2-3").should eq(["2026-2-3 is not a date burl can read."])
  end
end

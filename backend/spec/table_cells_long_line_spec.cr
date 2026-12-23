require "./spec_helper"

describe "a row merged by cell on a line that holds more than ASCII" do
  it "takes the copy's cells, asks about the ones both changed, and keeps the rest" do
    merged = Burl::TableCells.merge("| é | b | c |", "| é | bé | c |", "| é2 | bè | c2 |").not_nil!
    merged.text.should eq("| é2 | bé | c2 |")
    merged.conflicts.should eq([1])
    merged.from_theirs.should eq([0, 2])
  end
end

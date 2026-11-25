require "./spec_helper"
require "../src/burl_ui/table_totals"

# Plan 1009, TABLE-TOTALS: what a column's total says, with no raylib in
# it (frames totals-count-and-sum, totals-mixed-text and totals-filtered
# on review 1459, approved by Paul 2026-11-18).
private alias Totals = Burl::UI::TableTotals
private alias Kind = BurlMd::TotalKind

describe Burl::UI::TableTotals do
  describe ".total" do
    it "counts a column's cells that are not empty" do
      Totals.total(["parser", "tables", "", "docs"], Kind::Count).should eq Totals::Total.new("count 3", [] of Int32)
    end

    it "sums a column's numbers, as frame totals-count-and-sum does" do
      Totals.total(["3", "5", "2.5", "1.5", "2"], Kind::Sum).should eq Totals::Total.new("sum 14", [] of Int32)
    end

    it "leaves out a cell that is not a number by the sort's rule, and says which" do
      total = Totals.total(["120", "$200", "TBD", "", "240"], Kind::Sum)
      total.should eq Totals::Total.new("sum 360", [1, 2])
      Totals.total(["1,200", "40%", "3h", "7"], Kind::Sum).left_out.should eq [0, 1, 2]
    end

    it "takes every form the sort's NUMBER takes: a sign, a bare point either side" do
      Totals.total(["+3", "-4", ".5", "2."], Kind::Sum).text.should eq "sum 1.5"
    end
  end

  describe ".sum" do
    it "adds exactly, so 0.1 and 0.2 make 0.3" do
      Totals.sum(["0.1", "0.2"]).should eq "0.3"
    end

    it "drops trailing zeros and never rounds: 2.5 and 1.5 make 4, 1.25 and 1.30 make 2.55" do
      Totals.sum(["2.5", "1.5"]).should eq "4"
      Totals.sum(["1.25", "1.30"]).should eq "2.55"
    end

    it "carries a negative total, and writes no minus on zero" do
      Totals.sum(["3", "-4.5"]).should eq "-1.5"
      Totals.sum(["-2", "2"]).should eq "0"
      Totals.sum(["-0.0"]).should eq "0"
    end

    it "adds numbers longer than any machine integer holds, with no separator" do
      Totals.sum(["99999999999999999999999999999999999999999", "1"]).should eq "100000000000000000000000000000000000000000"
    end

    it "is 0 for no numbers" do
      Totals.sum([] of String).should eq "0"
    end
  end

  describe ".cycle" do
    it "turns a total on as a count, then a sum, then off" do
      Totals.cycle(nil, true).should eq Kind::Count
      Totals.cycle(Kind::Count, true).should eq Kind::Sum
      Totals.cycle(Kind::Sum, true).should be_nil
    end

    it "skips the sum for a column with no number in it" do
      Totals.cycle(Kind::Count, false).should be_nil
    end
  end

  describe "the words under the strip" do
    it "says how many cells a sum left out" do
      Totals.left_out_text(2).should eq "2 not numbers"
      Totals.left_out_text(1).should eq "1 not a number"
    end

    it "says how many rows a filtered table's totals add up" do
      Totals.shown_text(3).should eq "of the 3 rows shown"
      Totals.shown_text(1).should eq "of the 1 row shown"
    end
  end
end

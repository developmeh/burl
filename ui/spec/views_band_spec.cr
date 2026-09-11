require "./spec_helper"
require "../src/burl_ui/views_band"

# The saved-view band's arithmetic (#507): which lines it draws, how
# tall it is, and which of three gestures a pixel means. Specced rather
# than photographed for `context_section.cr`'s reason -- a golden can
# show that a view expanded and cannot say that the chevron's target
# stops before the title, which is the difference between AC 6 and AC 7.
private alias Band = Burl::UI::ViewsBand

private def entry(id : Int64, title : String, clauses = [] of String, expanded = false)
  Band::Entry.new(id: id, title: title, clauses: clauses, expanded: expanded)
end

describe Burl::UI::ViewsBand do
  describe "#rows" do
    it "draws one line per view, collapsed" do
      band = Band.new([entry(1_i64, "Open burl work", ["+burl"]), entry(2_i64, "Inbox")])
      band.rows.map(&.text).should eq(["> Open burl work", "> Inbox"])
      band.rows.map(&.clause).should eq([false, false])
      band.rows.map(&.view_id).should eq([1_i64, 2_i64])
    end

    it "expands in place, under the view and above the next one" do
      # W1-C: the filters appear between their view and the view below
      # it, not in a panel somewhere else. The order is the whole claim.
      band = Band.new([
        entry(1_i64, "Open burl work", ["+burl", "tasks"], expanded: true),
        entry(2_i64, "Inbox"),
      ])
      band.rows.map(&.text).should eq([
        "v Open burl work", "    +burl", "    tasks", "> Inbox",
      ])
      band.rows.map(&.clause).should eq([false, true, true, false])
      # Every line belongs to the view it was drawn under, which is what
      # lets a click on a filter line select that view.
      band.rows.map(&.view_id).should eq([1_i64, 1_i64, 1_i64, 2_i64])
    end

    it "expands a view with no filters at all to nothing extra" do
      # A view can be filter-only or text-only; one with neither is a
      # `find:` that was saved empty. The chevron still turns, and there
      # is deliberately no "(none)" line -- the band is not a section.
      band = Band.new([entry(1_i64, "Everything", expanded: true)])
      band.rows.map(&.text).should eq(["v Everything"])
    end
  end

  describe "#height" do
    it "is the rows plus the divider" do
      Band.new([entry(1_i64, "A"), entry(2_i64, "B")]).height(22, 1).should eq(45)
      Band.new([entry(1_i64, "A", ["+burl"], expanded: true)]).height(22, 1).should eq(45)
    end

    it "is zero with no views, divider included" do
      # A file nobody has saved a view in pays no pixels for the feature.
      Band.new([] of Band::Entry).height(22, 1).should eq(0)
      Band.new([] of Band::Entry).empty?.should be_true
    end
  end

  describe "#row_at" do
    it "answers nil above and below the band rather than clamping" do
      band = Band.new([entry(1_i64, "A"), entry(2_i64, "B")])
      band.row_at(0).not_nil!.view_id.should eq(1_i64)
      band.row_at(1).not_nil!.view_id.should eq(2_i64)
      band.row_at(2).should be_nil
      band.row_at(-1).should be_nil
    end
  end

  describe ".zone" do
    it "separates the chevron, the row and the x on a view's own line" do
      row = Band.new([entry(1_i64, "A")]).rows.first
      Band.zone(row, 5, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Chevron)
      Band.zone(row, 60, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Row)
      Band.zone(row, 204, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Remove)
      # The boundaries themselves, because an off-by-one here is a
      # chevron that eats the first letter or an `x` that cannot be hit.
      Band.zone(row, 16, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Row)
      Band.zone(row, 199, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Row)
      Band.zone(row, 200, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Remove)
    end

    it "gives a filter line no chevron and no x, wherever the pointer is" do
      # AC 6 and AC 7 are different gestures and this is where they stay
      # different: a filter line cannot expand anything and cannot delete
      # anything, so every pixel of it means "select this view".
      rows = Band.new([entry(1_i64, "A", ["+burl"], expanded: true)]).rows
      clause = rows[1]
      clause.clause.should be_true
      [0, 5, 60, 204].each do |px|
        Band.zone(clause, px, chevron_right: 16, remove_left: 200).should eq(Band::Zone::Row)
      end
    end
  end
end

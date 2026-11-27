require "./spec_helper"
require "../src/burl_ui/stamp_drop"

alias SDrop = Burl::UI::StampDrop

# The page of a 1280 x 800 window: the body pane from x 400, 660 wide, the
# text from y 22 down to the footer at 780. The panel bottom right, the RUN
# bar across the foot.
private SD_PAGE  = {400, 22, 660, 758}
private SD_PANEL = {802, 488, 250, 284}
private SD_BAR   = {400, 748, 660, 32}

describe Burl::UI::StampDrop do
  describe ".pins? (rulings a and c)" do
    it "pins a drag released anywhere on the page, empty space included" do
      SDrop.pins?(500, 100, SD_PAGE, [SD_PANEL, SD_BAR]).should be_true
      SDrop.pins?(1000, 400, SD_PAGE, [SD_PANEL, SD_BAR]).should be_true
      SDrop.pins?(400, 22, SD_PAGE, [SD_PANEL, SD_BAR]).should be_true
    end

    it "pins nothing for a drag released on the panel" do
      SDrop.pins?(900, 600, SD_PAGE, [SD_PANEL, SD_BAR]).should be_false
    end

    it "pins nothing for a drag released on the RUN bar, and pins just above it (under it, the sticker is hidden)" do
      SDrop.pins?(500, 760, SD_PAGE, [SD_PANEL, SD_BAR]).should be_false
      SDrop.pins?(500, 747, SD_PAGE, [SD_PANEL, SD_BAR]).should be_true
    end

    it "pins nothing for a drag released off the page: the tree, the context pane, the path row, the footer" do
      SDrop.pins?(200, 300, SD_PAGE, [] of SDrop::Rect).should be_false
      SDrop.pins?(1100, 300, SD_PAGE, [] of SDrop::Rect).should be_false
      SDrop.pins?(500, 10, SD_PAGE, [] of SDrop::Rect).should be_false
      SDrop.pins?(500, 790, SD_PAGE, [] of SDrop::Rect).should be_false
    end

    # Ruling b: a recipe's run is not asked. The decision is geometry only,
    # so a run in progress cannot change it; the bar is blocked whether or
    # not a run is going, because it is drawn either way.
    it "decides from the rectangles alone, so a running recipe changes nothing" do
      SDrop.pins?(500, 100, SD_PAGE, [SD_BAR]).should eq(SDrop.pins?(500, 100, SD_PAGE, [SD_BAR]))
      SDrop.pins?(500, 100, SD_PAGE, [SD_BAR]).should be_true
    end
  end

  describe ".middle (ruling d)" do
    it "centres the sticker on the visible page" do
      SDrop.middle(SD_PAGE, 44).should eq({400 + 308, 22 + 357})
    end
  end
end

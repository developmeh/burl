require "./spec_helper"
require "../src/burl_ui/stamp_button"

alias SButton = Burl::UI::StampButton

# A 1280 x 800 window: the body pane from x 400, 660 wide; the path row 22
# high at the top; "+ stamp" measures 45, so the button is 61 wide, its
# right end 6 in from the pane's.
private SB_X   = 400
private SB_W   = 660
private SB_ROW =  22
private SB_TW  =  45
private SB_PAD =   6

private def sb_rect(mx : Int32, my : Int32, available : Bool = true)
  SButton.rect(available, SB_X, SB_W, SB_ROW, SB_TW, SB_PAD, mx, my)
end

describe Burl::UI::StampButton do
  it "shows with the pointer over the path row, at the row's right end" do
    sb_rect(600, 10).should eq({993, 2, 61, 17})
  end

  it "is hidden with the pointer elsewhere: on the page, the tree, just under the row" do
    sb_rect(600, 300).should be_nil
    sb_rect(200, 10).should be_nil
    sb_rect(600, SB_ROW).should be_nil
    sb_rect(SB_X + SB_W, 10).should be_nil
  end

  it "shows anywhere along the row, its first and last pixel included" do
    sb_rect(SB_X, 0).should_not be_nil
    sb_rect(SB_X + SB_W - 1, SB_ROW - 1).should_not be_nil
  end

  it "is hidden over the row when the page cannot take a sticker" do
    sb_rect(600, 10, available: false).should be_nil
  end

  it "takes a press inside it while it shows" do
    SButton.pressed?(sb_rect(1000, 10), 1000, 10).should be_true
  end

  it "does nothing for a press at its spot while it is hidden" do
    # The spot the button occupies when shown, pressed while the panel is
    # open (not available): no button, so the press is not its.
    spot = sb_rect(1000, 10).not_nil!
    SButton.pressed?(sb_rect(1000, 10, available: false), spot[0] + 5, spot[1] + 5).should be_false
    SButton.pressed?(nil, 1000, 10).should be_false
  end

  it "does nothing for a press on the row beside it" do
    SButton.pressed?(sb_rect(600, 10), 600, 10).should be_false
  end
end

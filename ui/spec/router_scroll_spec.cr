require "./spec_helper"
require "../src/burl_ui/router_draw"

# The router window's notebook list scrolls when its cards do not fit (bug ROUTERSCROLL, note 2209): how much
# room the list gets, and what the wheel and Page Up / Page Down do to it. The drawing is the router-10
# scenarios in spec/router-render.
ROUTER_SCROLL_CARD = Burl::UI::RouterWindow::Draw::ROW_H + Burl::UI::RouterWindow::Draw::ROW_GAP

private def scrolled(total : Int32, visible : Int32, offset : Int32 = 0) : Burl::UI::RouterWindow::Panels
  panels = Burl::UI::RouterWindow::Panels.new
  panels.scroll_list_to(offset)
  panels.list.update(total, visible)
  panels
end

describe Burl::UI::RouterWindow::Draw::ListView do
  it "is as tall as its cards, and does not scroll, when they fit" do
    view = Burl::UI::RouterWindow::Draw::ListView.new(2 * ROUTER_SCROLL_CARD, 280)
    view.scrolls?.should be_false
    view.height.should eq(2 * ROUTER_SCROLL_CARD)
  end

  it "fits exactly when the cards are as tall as the room" do
    Burl::UI::RouterWindow::Draw::ListView.new(280, 280).scrolls?.should be_false
    Burl::UI::RouterWindow::Draw::ListView.new(281, 280).scrolls?.should be_true
  end

  it "is the room less a card's gap, and scrolls, when they do not" do
    view = Burl::UI::RouterWindow::Draw::ListView.new(5 * ROUTER_SCROLL_CARD, 280)
    view.scrolls?.should be_true
    view.height.should eq(280 - Burl::UI::RouterWindow::Draw::ROW_GAP)
  end

  it "ends where the room ends, whether it scrolls or not" do
    top = Burl::UI::RouterWindow::Draw::ROWS_TOP
    Burl::UI::RouterWindow::Draw::ListView.new(5 * ROUTER_SCROLL_CARD, 280).bottom.should eq(top + 280)
    Burl::UI::RouterWindow::Draw::ListView.new(2 * ROUTER_SCROLL_CARD, 280).bottom.should eq(top + 2 * ROUTER_SCROLL_CARD)
  end

  it "still shows one card in a window too short for any" do
    Burl::UI::RouterWindow::Draw::ListView.new(5 * ROUTER_SCROLL_CARD, 10).height.should eq(Burl::UI::RouterWindow::Draw::ROW_H)
  end
end

describe "Panels#scroll_list!" do
  it "moves one card a notch, the wheel down toward the end" do
    panels = scrolled(8 * ROUTER_SCROLL_CARD, 280)
    panels.scroll_list!(-1_f32, false, false, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(ROUTER_SCROLL_CARD)
    panels.scroll_list!(1_f32, false, false, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(0)
  end

  it "moves the list's own height a page" do
    panels = scrolled(8 * ROUTER_SCROLL_CARD, 280)
    panels.scroll_list!(0_f32, false, true, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(280)
    panels.scroll_list!(0_f32, true, false, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(0)
  end

  it "stops at the top and at the end" do
    panels = scrolled(8 * ROUTER_SCROLL_CARD, 280)
    panels.scroll_list!(3_f32, true, false, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(0)
    5.times { panels.scroll_list!(0_f32, false, true, ROUTER_SCROLL_CARD) }
    panels.list.offset.should eq(8 * ROUTER_SCROLL_CARD - 280)
  end

  it "does nothing on a frame with no wheel and no key" do
    panels = scrolled(8 * ROUTER_SCROLL_CARD, 280, 100)
    panels.scroll_list!(0_f32, false, false, ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(100)
  end

  it "clamps a scenario's \"end\" to the list's end, and to the top once a taller window fits it all" do
    panels = scrolled(8 * ROUTER_SCROLL_CARD, 280, Int32::MAX)
    panels.list.offset.should eq(8 * ROUTER_SCROLL_CARD - 280)
    panels.list.update(8 * ROUTER_SCROLL_CARD, 8 * ROUTER_SCROLL_CARD)
    panels.list.offset.should eq(0)
  end
end

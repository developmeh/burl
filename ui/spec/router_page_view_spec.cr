require "./spec_helper"
require "../src/burl_ui/router_draw"

# A router notebook's page while the notice that a code was used takes its room: what is under the code scrolls, a press
# counts where a button is seen, and on the button it went down on. The drawing is the router-code-used-crowded scenes.
private alias RW = Burl::UI::RouterWindow

# Where that part starts and ends in the crowded scene: under the Sign band and the router's words, above a sentence of
# two lines.
private CROWDED_TOP    = 321
private CROWDED_BOTTOM = 486

private def crowded_page : RW::PairsPage
  spec = JSON.parse(File.read("#{__DIR__}/router-render/fixtures/router-code-used-crowded.json"))
  RW::PairsPage.from_fixture(spec["pairs"], RW::Entry.new("Recipes", "~/notes/recipes.burl", "/n/recipes/", "serving"))
end

private def view_of(page : RW::PairsPage, top : Int32 = CROWDED_TOP, bottom : Int32 = CROWDED_BOTTOM) : RW::PageView
  RW::PairsDraw.under_code(page, top, bottom).tap { |view| page.scroll.update(view.content, view.height) }
end

private def use(id : Int32, count : Int32) : Burl::UI::CodeUseWords::Use
  Burl::UI::CodeUseWords::Use.new(id.to_i64, "fetched", "192.168.1.77", count, Time.utc(2026, 12, 25, 14, 32))
end

describe "a router notebook's page with a notice on it" do
  it "scrolls when a card, a key and the notice do not all fit, and not when they do" do
    view_of(crowded_page).scrolls?.should be_true
    view_of(crowded_page, 244, 1200).scrolls?.should be_false
    page = crowded_page
    page.code_uses.from_fixture!(JSON.parse(%({"lines": []})))
    view_of(page).scrolls?.should be_false
  end

  it "shows the waiting card and the notice's heading whole, before any scrolling" do
    view = view_of(crowded_page)
    view.notice_top.should eq(view.top + RW::PairsDraw::REQUEST_H + RW::PairsDraw::FIRST_CARD_GAP)
    # The heading is 14 px tall, 10 under the box's edge.
    (view.notice_top + 10 + 14).should be <= view.bottom
  end

  it "has one card above the notice, and the others under it" do
    page = crowded_page
    one = view_of(page)
    page.requests << RW::WaitingRequest.new("r2", "SHA256:second", "tablet", "192.168.1.62", "a . b", 110)
    page.requests << RW::WaitingRequest.new("r3", "SHA256:third", "laptop", "192.168.1.63", "c . d", 20)
    three = view_of(page)
    three.notice_top.should eq(one.notice_top)
    (three.content - one.content).should eq(2 * (RW::PairsDraw::REQUEST_H + 10))
    page.cards.first.id.should eq("r3")
  end

  it "starts with the notice when nothing waits" do
    page = crowded_page
    page.requests.clear
    view_of(page).notice_top.should eq(CROWDED_TOP)
  end

  it "scrolls to the notice for a line that was not on the screen" do
    page = crowded_page
    view = view_of(page)
    page.placed!(view, 154)
    page.scroll_to_notice!
    (view.notice_top - page.scroll.offset).should eq(view.top)
  end

  it "reaches its own end: the last key is above the edge" do
    page = crowded_page
    view = view_of(page)
    5.times { page.scroll!(0_f32, false, true) }
    page.scroll.offset.should eq(view.content - view.height)
  end

  it "stays where it is when something arrives, and is held to the end when something leaves" do
    page = crowded_page
    view_of(page)
    page.scroll!(-3_f32, false, false)
    was = page.scroll.offset
    page.keys << page.keys[0]
    view_of(page)
    page.scroll.offset.should eq(was)
    page.scroll!(0_f32, false, true)
    page.scroll!(0_f32, false, true)
    page.keys.clear
    view = view_of(page)
    page.scroll.offset.should eq(view.content - view.height)
  end
end

describe RW::PairsHits do
  it "takes a press only on the part of a button that is seen" do
    hits = RW::PairsHits.new
    hits.was_me = {24, 300, 110, 28}
    hits.allow << {"r1", {38, 470, 110, 30}}
    hits.reject << {"r1", {158, 490, 110, 30}}
    hits.back = {24, 34, 110, 22}
    hits.clip!(RW::PageView.new(CROWDED_TOP, CROWDED_BOTTOM, 456, true, 485))
    hits.at(40, 310).should be_nil
    hits.at(40, 325).should eq({"was-me", ""})
    hits.at(40, 485).should eq({"allow", "r1"})
    hits.at(40, 486).should be_nil
    hits.at(160, 495).should be_nil
    hits.at(30, 40).should eq({"back", ""})
  end
end

describe "a press on a router notebook's page" do
  it "counts when it comes up on the button it went down on" do
    page = crowded_page
    page.press?({"allow", "r1"}, true, false).should be_false
    page.press?({"allow", "r1"}, false, false).should be_false
    page.press?({"allow", "r1"}, false, true).should be_true
    page.press?({"allow", "r1"}, false, true).should be_false
  end

  it "does nothing when another request, another button or nothing is there by then" do
    [{"allow", "r2"}, {"reject", "r1"}, {"was-me", ""}, nil].each do |other|
      page = crowded_page
      page.press?({"allow", "r1"}, true, false)
      page.press?(other, false, true).should be_false
    end
    page = crowded_page
    page.press?(nil, true, false)
    page.press?(nil, false, true).should be_false
    page.press?({"allow", "r1"}, false, true).should be_false
  end

  it "answers the lines that were on the screen when it went down" do
    page = crowded_page
    page.code_uses.saw!([use(7, 1)], [use(7, 1)])
    page.press?({"was-me", ""}, true, false)
    page.code_uses.saw!([use(7, 3), use(8, 1)], [use(7, 3), use(8, 1)])
    page.press?({"was-me", ""}, false, true).should be_true
    page.code_uses.seen.should eq("7:1")
  end
end

describe "a press just after a card arrived, left or moved" do
  it "is not taken under the code for half a second, and is after that" do
    page = crowded_page
    page.requests.clear
    start = Time.instant
    page.placed!(view_of(page), 154, start)
    page.press?({"end-access", ""}, true, false, start)
    page.press?({"end-access", ""}, false, true, start).should be_true

    page.requests << RW::WaitingRequest.new("r2", "SHA256:second", "tablet", "192.168.1.62", "a . b", 110)
    page.placed!(view_of(page), 154, start + 10.seconds)
    # The card's Allow is where End access was.
    [{"allow", "r2"}, {"end-access", ""}].each do |target|
      page.press?(target, true, false, start + 10.4.seconds)
      page.press?(target, false, true, start + 12.seconds).should be_false
    end
    page.placed!(view_of(page), 154, start + 10.5.seconds)
    page.press?({"end-access", ""}, true, false, start + 10.5.seconds)
    page.press?({"end-access", ""}, false, true, start + 10.6.seconds).should be_true
  end

  it "is not taken either when a card leaves or the notice grows" do
    page = crowded_page
    start = Time.instant
    page.placed!(view_of(page), 154, start)
    page.placed!(view_of(page), 173, start + 10.seconds)
    page.press?({"allow", "r1"}, true, false, start + 10.1.seconds)
    page.press?({"allow", "r1"}, false, true, start + 10.2.seconds).should be_false
    page.requests.clear
    page.placed!(view_of(page), 173, start + 20.seconds)
    page.press?({"was-me", ""}, true, false, start + 20.1.seconds)
    page.press?({"was-me", ""}, false, true, start + 20.2.seconds).should be_false
  end

  it "is taken by the first card and the notice while other cards come and go under them" do
    page = crowded_page
    start = Time.instant
    page.placed!(view_of(page), 154, start)
    [{"end-access", ""}, {"was-me", ""}, {"allow", "r1"}].each_with_index do |target, i|
      at = start + (10 * (i + 1)).seconds
      page.requests << RW::WaitingRequest.new("late#{i}", "SHA256:late", "tablet", "192.168.1.62", "a . b", 110 + i)
      page.placed!(view_of(page), 154, at)
      page.press?({"allow", "late#{i}"}, true, false, at + 0.1.seconds)
      page.press?({"allow", "late#{i}"}, false, true, at + 0.2.seconds).should be_false
      page.press?({"stop", "a key"}, true, false, at + 0.2.seconds)
      page.press?({"stop", "a key"}, false, true, at + 0.3.seconds).should be_false
      page.press?(target, true, false, at + 0.3.seconds)
      page.press?(target, false, true, at + 0.4.seconds).should be_true
    end
  end

  it "is not taken when the page moved because something at its end left" do
    [true, false].each do |a_card|
      page = crowded_page
      page.requests << RW::WaitingRequest.new("late", "SHA256:late", "tablet", "192.168.1.62", "a . b", 110)
      start = Time.instant
      draw = ->(at : Time::Instant) do
        view = RW::PairsDraw.under_code(page, CROWDED_TOP, CROWDED_BOTTOM)
        page.placed!(view, 154, at)
        page.held_to!(view.content, view.height, at)
      end
      draw.call(start)
      5.times { page.scroll!(0_f32, false, true) }
      draw.call(start + 5.seconds)
      page.press?({"allow", "r1"}, true, false, start + 5.1.seconds)
      page.press?({"allow", "r1"}, false, true, start + 5.2.seconds).should be_true

      a_card ? page.requests.pop : page.keys.pop
      draw.call(start + 10.seconds)
      [{"allow", "r1"}, {"end-access", ""}, {"stop", "a key"}].each do |target|
        page.press?(target, true, false, start + 10.1.seconds)
        page.press?(target, false, true, start + 10.2.seconds).should be_false
      end
      draw.call(start + 10.5.seconds)
      page.press?({"allow", "r1"}, true, false, start + 10.6.seconds)
      page.press?({"allow", "r1"}, false, true, start + 10.7.seconds).should be_true
    end
  end

  it "is taken at once while a browser reads again and again: a line that counts up moves nothing" do
    [{"end-access", ""}, {"was-me", ""}, {"allow", "r1"}, {"sign-out", "a browser"}].each do |target|
      page = crowded_page
      start = Time.instant
      # The page is asked for and drawn five times a second, each time with one more read. The height of all that is under
      # the code has the notice's in it.
      draw = ->(reads : Int32) do
        lines = [1, 2, 3, 4].map { |i| {kind: "fetched_part", address: "192.168.1.7#{i}", count: reads, at: "14:3#{i}"} }
        page.code_uses.from_fixture!(JSON.parse({lines: lines, more: 5 + reads, more_moved: 5 + reads, showing: true, browsers: 1}.to_json))
        view = view_of(page)
        page.placed!(view, view.content, start + (200 * reads).milliseconds)
      end
      (1..20).each { |reads| draw.call(reads) }
      page.press?(target, true, false, start + 4010.milliseconds)
      draw.call(21)
      page.press?(target, false, true, start + 4210.milliseconds).should be_true
    end
  end

  it "is taken above the code at any time" do
    page = crowded_page
    start = Time.instant
    page.placed!(view_of(page), 154, start)
    page.requests.clear
    page.placed!(view_of(page), 154, start + 10.seconds)
    RW::PairsHits::ABOVE_CODE.each do |name|
      page.press?({name, ""}, true, false, start + 10.1.seconds)
      page.press?({name, ""}, false, true, start + 10.2.seconds).should be_true
    end
  end
end

describe RW::CodeUseNotice do
  it "counts a line that scrolled away as it was, and one never seen not at all" do
    notice = RW::CodeUseNotice.new("recipes")
    notice.saw!([use(7, 1), use(8, 1)], [use(7, 1)])
    notice.seen.should eq("7:1")
    notice.saw!([use(7, 4), use(8, 1)], [use(8, 1)])
    notice.seen.should eq("7:1,8:1")
    notice.saw!([use(8, 1)], [use(8, 1)])
    notice.seen.should eq("8:1")
  end
end

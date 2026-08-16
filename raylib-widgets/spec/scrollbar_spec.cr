require "./spec_helper"
require "../src/raylib-widgets/scrollbar"

describe RaylibWidgets::Scrollbar do
  it "starts at offset 0" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10)
    sb.offset.should eq(0)
  end

  it "computes max_offset as total minus visible, floored at 0" do
    RaylibWidgets::Scrollbar.new(total: 100, visible: 10).max_offset.should eq(90)
    RaylibWidgets::Scrollbar.new(total: 5, visible: 10).max_offset.should eq(0)
  end

  it "scroll moves by delta, clamped to [0, max_offset]" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10)
    sb.scroll(5)
    sb.offset.should eq(5)
    sb.scroll(-100)
    sb.offset.should eq(0)
    sb.scroll(1000)
    sb.offset.should eq(90)
  end

  it "scroll_to jumps directly, clamped" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10)
    sb.scroll_to(50)
    sb.offset.should eq(50)
    sb.scroll_to(-5)
    sb.offset.should eq(0)
    sb.scroll_to(9999)
    sb.offset.should eq(90)
  end

  it "ensure_visible scrolls down just enough to reveal an index below the window" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
    sb.ensure_visible(7)
    sb.offset.should eq(3) # 7 - 5 + 1
  end

  it "ensure_visible scrolls up just enough to reveal an index above the window" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 3)
    sb.ensure_visible(1)
    sb.offset.should eq(1)
  end

  it "ensure_visible does nothing if the index is already visible" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 3)
    sb.ensure_visible(4)
    sb.offset.should eq(3)
  end

  it "update re-clamps offset when total/visible shrink" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10, offset: 50)
    sb.update(20, 10)
    sb.offset.should eq(10) # new max_offset
  end

  it "update does not reset offset to 0 when it's still valid" do
    sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10, offset: 5)
    sb.update(200, 10)
    sb.offset.should eq(5)
  end

  # Ticket #75: the wheel-versus-selection arbitration. This is the one
  # half of that bug that is testable at all without a real display --
  # every consumer drives it from a frame loop whose update pass turns
  # the wheel and whose draw pass asks for the selection, which is
  # exactly the sequence each of these spells out.
  describe "following" do
    it "follows a selection into view like ensure_visible, by default" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.following?.should be_true
      sb.follow(7)
      sb.offset.should eq(3) # 7 - 5 + 1, same as ensure_visible
    end

    it "stops following once the wheel has moved the view" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.follow(0)
      sb.scroll(20)
      sb.following?.should be_false
      # The frame the wheel turned on: update pass scrolled, draw pass
      # asks for the (now off-screen) selection. Before #75 this line
      # put the offset straight back and the wheel read as dead.
      sb.follow(0)
      sb.offset.should eq(20)
    end

    it "picks following back up when the selection actually moves" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.follow(0)
      sb.scroll(20)
      sb.follow(0)
      sb.offset.should eq(20)
      sb.follow(1) # Down: a different index, so the view is handed back
      sb.following?.should be_true
      sb.offset.should eq(1) # 1 is above the window, so scroll up to it
    end

    it "keeps following a selection that moves while the view is elsewhere" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.follow(2)
      sb.scroll(50)
      sb.follow(3)
      sb.offset.should eq(3)
      sb.follow(4) # and stays with it from there
      sb.offset.should eq(3)
    end

    it "follow! hands the view back with the index unchanged" do
      # A key that expands a row, or one that runs into the end of the
      # list: the selection is the same index it was, and the view still
      # has to come back to it.
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.follow(2)
      sb.scroll(50)
      sb.follow(2)
      sb.offset.should eq(50)
      sb.follow!
      sb.follow(2)
      sb.offset.should eq(2)
    end

    it "leaves following alone across scroll_to and update" do
      # Both are "the list is showing something new" resets, not
      # gestures -- a re-run search, a resize. A reset that dropped
      # following would leave the list unable to chase its selection.
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.follow(2)
      sb.scroll_to(40)
      sb.update(100, 5)
      sb.following?.should be_true
      sb.follow(2)
      sb.offset.should eq(2)
    end

    it "leaves ensure_visible unconditional" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 5, offset: 0)
      sb.scroll(20)
      sb.ensure_visible(0)
      sb.offset.should eq(0)
    end
  end

  describe "thumb geometry" do
    it "fills the whole track when everything is already visible" do
      sb = RaylibWidgets::Scrollbar.new(total: 5, visible: 10)
      sb.thumb(200).should eq({0, 200})
    end

    it "sizes and positions the thumb proportionally" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10, offset: 0)
      sb.thumb(200).should eq({0, 20}) # 10/100 of a 200 track = 20, at the top

      sb.scroll_to(90)                   # max_offset
      sb.thumb(200).should eq({180, 20}) # pinned to the bottom of the track

      sb.scroll_to(45) # halfway
      sb.thumb(200).should eq({90, 20})
    end

    it "never shrinks the thumb below 5% of the track" do
      sb = RaylibWidgets::Scrollbar.new(total: 1000, visible: 10)
      length = sb.thumb(100)[1]
      length.should eq(5) # 100 * 0.05, the floor -- the raw ratio would give 1
    end

    it "offset_for_thumb_position round-trips a thumb drag back to an offset" do
      sb = RaylibWidgets::Scrollbar.new(total: 100, visible: 10)
      sb.offset_for_thumb_position(200, 90).should eq(45)
      sb.offset_for_thumb_position(200, 0).should eq(0)
      sb.offset_for_thumb_position(200, 180).should eq(90)
    end
  end
end

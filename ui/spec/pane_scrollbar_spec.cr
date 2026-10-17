require "./spec_helper"
require "../src/burl_ui/pane_scrollbar"

# The pane bar's two gestures, driven with no window: a drag of the thumb
# and a press on the track (BUG GUIDEBAR, plan 285). The track is 100 px
# tall at y 50, over 40 rows of which 10 show, so the thumb is 25 px and
# the 75 px left over spans offsets 0 to 30.
private def pane_bar(offset = 0)
  model = RaylibWidgets::Scrollbar.new(total: 40, visible: 10, offset: offset)
  bar = Burl::UI::PaneScrollbar.new
  bar.drawn({200, 50, 6, 100})
  {bar, model}
end

describe Burl::UI::PaneScrollbar do
  it "drags the thumb and keeps the point it was grabbed by" do
    bar, model = pane_bar
    model.thumb(100).should eq({0, 25})
    bar.update(model, 202, 60, pressed: true, down: true)
    bar.dragging?.should be_true
    model.offset.should eq(0)
    # The thumb was grabbed 10 px down, so the pointer at y 97 puts its
    # top 37 px into the track: 37/75 of 30 rows, rounded, is 15.
    bar.update(model, 202, 97, pressed: false, down: true)
    model.offset.should eq(model.offset_for_thumb_position(100, 37))
    model.offset.should eq(15)
    bar.update(model, 202, 200, pressed: false, down: true)
    model.offset.should eq(30)
  end

  it "jumps the thumb's middle to a press on the track, and that press can drag" do
    bar, model = pane_bar
    bar.update(model, 202, 140, pressed: true, down: true)
    # 90 px into the track, less half the thumb (12), is 78: past the
    # 75 px of travel, so the end.
    model.offset.should eq(30)
    bar.dragging?.should be_true
    bar.update(model, 202, 50, pressed: false, down: true)
    model.offset.should eq(0)
  end

  it "stops the view following the caret, as the wheel does" do
    bar, model = pane_bar
    model.follow(0)
    bar.update(model, 202, 140, pressed: true, down: true)
    # Still following, the next frame's `#follow` would pull it back to 0.
    model.follow(0)
    model.offset.should eq(30)
  end

  it "lets go on release" do
    bar, model = pane_bar
    bar.update(model, 202, 60, pressed: true, down: true)
    bar.update(model, 202, 60, pressed: false, down: false)
    bar.dragging?.should be_false
    bar.update(model, 202, 140, pressed: false, down: true)
    model.offset.should eq(0)
  end

  it "ignores a press beside the track" do
    bar, model = pane_bar
    bar.update(model, 206, 140, pressed: true, down: true)
    bar.update(model, 199, 140, pressed: true, down: true)
    bar.update(model, 202, 150, pressed: true, down: true)
    bar.dragging?.should be_false
    model.offset.should eq(0)
  end

  it "takes no press once no bar is drawn, and holds a drag until release" do
    bar, model = pane_bar
    bar.update(model, 202, 60, pressed: true, down: true)
    bar.forget!
    # The track went away under a held thumb: the drag scrolls nothing,
    # and still owns the pointer, so a splitter cannot start under it.
    bar.update(model, 202, 140, pressed: false, down: true)
    bar.dragging?.should be_true
    model.offset.should eq(0)
    bar.update(model, 202, 140, pressed: false, down: false)
    bar.dragging?.should be_false
    bar.drawn(nil)
    bar.update(model, 202, 140, pressed: true, down: true)
    bar.dragging?.should be_false
    model.offset.should eq(0)
  end

  it "picks a held drag back up if the track returns before release" do
    bar, model = pane_bar
    bar.update(model, 202, 60, pressed: true, down: true)
    bar.forget!
    bar.update(model, 202, 97, pressed: false, down: true)
    bar.drawn({200, 50, 6, 100})
    bar.update(model, 202, 97, pressed: false, down: true)
    model.offset.should eq(15)
  end
end

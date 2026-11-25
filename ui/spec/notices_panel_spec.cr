require "./spec_helper"
require "../src/burl_ui/notices_panel"
require "./recording_canvas"

private def press(escape = false, left = false, wheel = 0.0_f32, x = 0, y = 0)
  RaylibCompose::Input.new(escape_pressed: escape, left_pressed: left, wheel: wheel, mouse_x: x, mouse_y: y)
end

private def entry(at, text)
  Burl::UI::NoticeLog::Entry.new(at, text)
end

# `NoticesPanel` is REVIEW 1751's frames notices-2-history and
# notices-3-empty: a 700x440 box centred on the window, the title and
# "esc  close" over a rule, then each notice with its time, newest first.
describe Burl::UI::NoticesPanel do
  view = RaylibCompose::Viewport.new(1280, 780)
  rect = RaylibCompose::Rect.new(290, 170, 700, 440)

  it "is the 700x440 box centred over the content area" do
    Burl::UI::NoticesPanel.new(([] of Burl::UI::NoticeLog::Entry), 16).placement(view).w.should eq 700
  end

  it "draws each notice's time and text on its own row, in the order given" do
    canvas = RecordingCanvas.new
    entries = [entry("14:33:02", "newest"), entry("14:31:09", "oldest")]
    Burl::UI::NoticesPanel.new(entries, 16).draw(canvas, rect)
    canvas.calls.should contain %(text "14:33:02" 306 222 16 Hint)
    canvas.calls.should contain %(text "newest" 380 222 16 Text)
    canvas.calls.should contain %(text "14:31:09" 306 250 16 Hint)
    canvas.calls.should contain %(text "oldest" 380 250 16 Text)
    canvas.calls.index!(%(text "newest" 380 222 16 Text)).should be < canvas.calls.index!(%(text "oldest" 380 250 16 Text))
  end

  it "says so when there is nothing to show, and draws no row" do
    canvas = RecordingCanvas.new
    Burl::UI::NoticesPanel.new(([] of Burl::UI::NoticeLog::Entry), 16).draw(canvas, rect)
    canvas.calls.should contain %(text "No notices yet" 306 226 16 Hint)
    canvas.calls.count(&.includes?("Text")).should eq 1 # the title only
  end

  it "draws the title and the close hint over a rule" do
    canvas = RecordingCanvas.new
    Burl::UI::NoticesPanel.new(([] of Burl::UI::NoticeLog::Entry), 16).draw(canvas, rect)
    canvas.calls.should contain %(text "NOTICES" 306 184 16 Text)
    canvas.calls.should contain "hrule panel.notices.rule 290 208 700 Rule"
  end

  it "scrolls a list longer than the box, and only that" do
    canvas = RecordingCanvas.new
    entries = (0...30).map { |i| entry("00:00:%02d" % i, "notice #{i}") }
    panel = Burl::UI::NoticesPanel.new(entries, 16)
    panel.draw(canvas, rect)
    canvas.calls.count(&.starts_with?(%(text "notice))).should eq 13
    panel.update(press(wheel: -1.0_f32), rect)
    panel.scroll_offset.should be > 0
  end

  it "asks to be dismissed on Escape, and by a press outside the box" do
    panel = Burl::UI::NoticesPanel.new(([] of Burl::UI::NoticeLog::Entry), 16)
    panel.update(press(escape: true), rect).dismiss?.should be_true
    panel.update(press(left: true, x: 289, y: 170), rect).dismiss?.should be_true
    panel.update(press(left: true, x: 290, y: 170), rect).stay?.should be_true
    panel.update(press, rect).stay?.should be_true
  end
end

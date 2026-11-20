require "./spec_helper"
require "../src/burl_ui/updates_face"

# The Updates view's words (plan 369 slice 3; frames U6, U8, U9, U10,
# U12 and the 2026-11-06 rulings on plan 369). What is drawn where is
# ui/spec/render's.

private alias W = Burl::Updates::Window

describe Burl::UI::UpdatesFace do
  # REVIEW 1522 S3, frame 369-R2.
  describe "remarks (REVIEW 1522 S3)" do
    face = Burl::UI::UpdatesFace

    it "counts new remarks on the 'you looked' line only when there are any" do
      face.count_line(W::Looked, 3, 1, 2).should eq "3 notes changed since you looked · 1 open question · 2 new remarks"
      face.count_line(W::Looked, 3, 1, 0).should eq "3 notes changed since you looked · 1 open question"
      face.count_line(W::Day, 3, 1, 2).should eq "3 notes changed in the last day"
      face.remarks_line(2, 1).should eq "2 new remarks in 1 note · any time"
      face.title(false, true).should eq "UPDATES ✎new"
      face.title(true, true).should eq "UPDATES ?open"
      Burl::UI::BellFace.remark_marker(2).should eq "✎ 2 new"
      Burl::UI::BellFace.remark_marker(0).should be_nil
    end

    it "says a remark-only row's news with whose newest, and no device id for a person's" do
      row = ->(author : String) {
        Burl::Updates::Row.new(note_id: 1_i64, title: "T", updated_at: "", said: Burl::Updates::Said::Remarked,
          added: 0, changed: 0, removed: 0, open: 0, remarks: 2, remark_line: "l", remark_author: author)
      }
      face.what(row.call("burl-mcp on lenovo")).should eq [{"2 new remarks, burl-mcp on lenovo", Burl::UI::BellFace::Part::Remark}]
      face.what(row.call("a" * 32)).should eq [{"2 new remarks", Burl::UI::BellFace::Part::Remark}]
    end
  end

  it "titles the view, and names the filter in the title while it is on (U8)" do
    Burl::UI::UpdatesFace.title(false).should eq "UPDATES"
    Burl::UI::UpdatesFace.title(true).should eq "UPDATES ?open"
  end

  it "labels the window tabs in the frames' order" do
    Burl::UI::UpdatesFace::TABS.map(&.[1]).should eq ["you looked", "day", "week", "all"]
    Burl::UI::UpdatesFace::TABS.map(&.[0]).should eq W.values
  end

  it "counts what a window lists, as U6 and U9 print it" do
    Burl::UI::UpdatesFace.count_line(W::Looked, 2, 1).should eq "2 notes changed since you looked · 1 open question"
    Burl::UI::UpdatesFace.count_line(W::Looked, 1, 3).should eq "1 note changed since you looked · 3 open questions"
    Burl::UI::UpdatesFace.count_line(W::Week, 5, 1).should eq "5 notes changed in the last week"
    Burl::UI::UpdatesFace.count_line(W::Day, 1, 0).should eq "1 note changed in the last day"
    Burl::UI::UpdatesFace.count_line(W::All, 9, 0).should eq "9 notes changed at any time"
  end

  it "counts open questions and the notes holding them (U8), and says tracking is off (U12)" do
    Burl::UI::UpdatesFace.questions_line(1, 1).should eq "1 open question in 1 note · any time"
    Burl::UI::UpdatesFace.questions_line(3, 2).should eq "3 open questions in 2 notes · any time"
    Burl::UI::UpdatesFace.off_line(1).should eq "1 open question · changes are not tracked in this notebook"
    Burl::UI::UpdatesFace.off_line(0).should eq "0 open questions · changes are not tracked in this notebook"
  end

  # Ruled 2026-11-06 (P7): the empty sentence, and only the wider windows.
  it "says a window is empty and offers only the wider ones" do
    Burl::UI::UpdatesFace.empty(W::Looked).should eq "Nothing has changed since you looked."
    Burl::UI::UpdatesFace.empty(W::Day).should eq "Nothing has changed in the last day."
    Burl::UI::UpdatesFace.empty(W::Week).should eq "Nothing has changed in the last week."
    Burl::UI::UpdatesFace.empty(W::All).should eq "Nothing has changed."
    Burl::UI::UpdatesFace.wider(W::Looked).should eq [W::Day, W::Week, W::All]
    Burl::UI::UpdatesFace.wider(W::Day).should eq [W::Week, W::All]
    Burl::UI::UpdatesFace.wider(W::Week).should eq [W::All]
    Burl::UI::UpdatesFace.wider(W::All).should be_empty
  end

  # Counts follow the tab (item 7): only a counted row says what changed.
  it "says what changed: the counts since you looked, 'changed' or 'new note' under a window" do
    row = ->(said : Burl::Updates::Said) do
      Burl::Updates::Row.new(note_id: 1_i64, title: "T", updated_at: "", said: said,
        added: 1, changed: 1, removed: 1, open: 0)
    end
    Burl::UI::UpdatesFace.what(row.call(Burl::Updates::Said::Counted)).map(&.[0])
      .should eq ["+1 added", "~1 changed", "-1 removed"]
    Burl::UI::UpdatesFace.what(row.call(Burl::Updates::Said::Changed)).should eq [{"changed", nil}]
    Burl::UI::UpdatesFace.what(row.call(Burl::Updates::Said::NewNote)).should eq [{"new note", nil}]
  end
end

# burl-support's F2 on b155df4f, ruled by burl-coordinator 2026-11-06:
# '← Updates' stays inside the pane. It sits 42 px in from the right edge,
# never left of the pane's 16 px inset, and is not offered at all in a pane
# narrower than the link and both insets.
describe "Burl::UI::UpdatesFace.back_x" do
  it "sits 42 px in from the pane's right edge where there is room (U11)" do
    Burl::UI::UpdatesFace.back_x(400, 640, 80).should eq 918
  end

  it "stops at the pane's left inset in a narrow pane" do
    Burl::UI::UpdatesFace.back_x(370, 120, 80).should eq 386
  end

  it "is nil in a pane too narrow for the link and both insets" do
    Burl::UI::UpdatesFace.back_x(370, 90, 80).should be_nil
    Burl::UI::UpdatesFace.back_x(370, 112, 80).should eq 386
    Burl::UI::UpdatesFace.back_x(370, 111, 80).should be_nil
  end
end

# burl-support's F3 on b155df4f (ruled by burl-coordinator, 2026-11-06):
# 'day' and 'week' roll while the view sits open and idle. The view asks for
# its rows again once a minute, and only while one of those two tabs is
# what it shows.
describe Burl::UI::UpdatesTicker do
  it "is due once a minute while the view shows 'day' or 'week'" do
    ticker = Burl::UI::UpdatesTicker.new
    ticker.tick(59.0, true, Burl::Updates::Window::Day, false).should be_false
    ticker.tick(1.5, true, Burl::Updates::Window::Day, false).should be_true
    ticker.tick(30.0, true, Burl::Updates::Window::Week, false).should be_false
    ticker.tick(30.0, true, Burl::Updates::Window::Week, false).should be_true
  end

  it "is never due under 'you looked' or 'all', with the filter on, or with the view closed, and starts again from zero" do
    ticker = Burl::UI::UpdatesTicker.new
    ticker.tick(120.0, true, Burl::Updates::Window::Looked, false).should be_false
    ticker.tick(120.0, true, Burl::Updates::Window::All, false).should be_false
    ticker.tick(120.0, true, Burl::Updates::Window::Day, true).should be_false
    ticker.tick(120.0, false, Burl::Updates::Window::Day, false).should be_false
    ticker.tick(59.0, true, Burl::Updates::Window::Day, false).should be_false
  end
end

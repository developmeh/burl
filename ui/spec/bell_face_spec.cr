require "./spec_helper"
require "../src/burl_ui/bell_face"

# The footer bell's words and times (plan 369 slice 2, frames U3, U4,
# U5 and U12c), specced rather than only photographed: the render
# harness pins the clock, the day and the zone, so no golden can show the
# rule that turns a time into what the popup prints.
private alias Face = Burl::UI::BellFace

private def bf_ny : Time::Location
  Time::Location.load("America/New_York")
end

describe Burl::UI::BellFace do
  # Paul, 2026-11-05: DDMMMYYYY, then 24-hour time and the zone, for
  # every row whatever its day.
  describe ".stamp" do
    it "prints day, English month, year, 24-hour time and zone: 05Nov2026 14:31 EST" do
      Face.stamp(Time.utc(2026, 11, 5, 19, 31, 5), bf_ny).should eq "05Nov2026 14:31 EST"
      Face.stamp(Time.utc(2026, 10, 2, 4, 5, 0), bf_ny).should eq "02Oct2026 00:05 EDT"
    end
  end

  describe ".when_label" do
    it "prints a stored UTC stamp through .stamp, in the local zone" do
      at = Time.utc(2026, 10, 28, 16, 20, 0)
      Face.when_label("2026-10-28T16:20:00.000Z", nil, nil).should eq Face.stamp(at)
      Face.when_label("2026-10-28T16:20:00.000Z", nil, nil).should match(/\A28Oct2026 \d\d:\d\d \S+\z/)
    end

    it "prints the pinned clock on the pinned day when they are set, as the harness sets them" do
      Face.when_label("2026-10-01T01:01:00.000Z", "14:32", "2026-08-23").should match(/\A23Aug2026 14:32 \S+\z/)
    end

    it "prints nothing for a stamp it cannot read" do
      Face.when_label("not a time", nil, nil).should eq ""
    end
  end

  # The start of a changed-note row's meta line, in the popup and in the
  # Updates view alike. Both arms: a readable stamp keeps its separator, so
  # the guard cannot pass by dropping the separator everywhere.
  describe ".when_prefix" do
    it "is the time and its separator for a stamp it can read" do
      Face.when_prefix("2026-10-01T01:01:00.000Z", "14:32", "2026-08-23").should match(/\A23Aug2026 14:32 \S+ · \z/)
    end

    it "is nothing for a stamp it cannot read, so no row starts with a stray separator" do
      Face.when_prefix("not a time", nil, nil).should eq ""
    end
  end

  # The popup's "what changed" stops at its edge with "..". Specced here
  # rather than photographed, because no reasonable scenario reaches it:
  # measured on the box (2026-11-19, plan 369 backlog), a row reading
  # "+2 added ~1 changed -1 removed" ends near x 300 of the 330 limit at the
  # popup's 340 px minimum, and a cut needs about 35 characters of parts,
  # e.g. "+10 added ~1000 changed -100 removed". bell-narrowest pins the
  # narrow window itself. A fixed 6 px per character stands in for the font.
  describe ".fit_parts" do
    six = ->(text : String) { text.size * 6 }
    parts = Face.what_parts(2, 1, 1) # "+2 added" (48), "~1 changed" (60), "-1 removed" (60)

    it "places every part, each after the one before and its space, when they fit" do
      placed, cut = Face.fit_parts(parts, 0, 200) { |t| six.call(t) }
      placed.map { |(text, _, x)| {text, x} }.should eq([{"+2 added", 0}, {"~1 changed", 54}, {"-1 removed", 120}])
      cut.should be_nil
    end

    it "stops at the first part that would run past the limit, and puts '..' where it would have started" do
      placed, cut = Face.fit_parts(parts, 0, 150) { |t| six.call(t) }
      placed.map(&.[0]).should eq(["+2 added", "~1 changed"])
      cut.should eq(120)
    end

    it "keeps a part that ends exactly at the limit" do
      placed, cut = Face.fit_parts(parts, 0, 180) { |t| six.call(t) }
      placed.size.should eq(3)
      cut.should be_nil
    end
  end

  describe ".asked_label" do
    it "reads the UUIDv7 milliseconds the same way, and nothing without them" do
      at = Time.utc(2026, 11, 4, 19, 30, 0)
      Face.asked_label(at.to_unix_ms, nil, nil).should eq "asked #{Face.stamp(at)}"
      Face.asked_label(at.to_unix_ms, "14:32", "2026-08-23").should match(/\Aasked 23Aug2026 14:32 \S+\z/)
      Face.asked_label(nil, nil, nil).should eq ""
    end
  end

  # BELLTABS (REVIEW 1165): each tab has its own count line (item 2), and
  # the tabs carry the bell's numbers; with tracking off, Changes has no
  # number (item 3, option B).
  describe ".tab_line" do
    it "says what the lit tab lists: notes changed on Changes, open questions on Questions" do
      Face.tab_line(Face::Tab::Changes, 2, 1, 1).should eq "2 notes changed since you looked"
      Face.tab_line(Face::Tab::Changes, 1, 0, 0).should eq "1 note changed since you looked"
      Face.tab_line(Face::Tab::Questions, 2, 1, 1).should eq "1 open question in 1 note"
      Face.tab_line(Face::Tab::Questions, 0, 3, 2).should eq "3 open questions in 2 notes"
    end
  end

  describe ".tab_label" do
    it "names each tab with its number, and Changes with none while tracking is off" do
      Face.tab_label(Face::Tab::Changes, true, 2, 1).should eq "Changes 2"
      Face.tab_label(Face::Tab::Questions, true, 2, 1).should eq "Questions 1"
      Face.tab_label(Face::Tab::Changes, false, 0, 3).should eq "Changes"
      Face.tab_label(Face::Tab::Questions, false, 0, 3).should eq "Questions 3"
    end
  end

  # REVIEW 1522 item 1 (frame 369-R1): the Remarks tab.
  describe "Remarks (REVIEW 1522)" do
    it "labels the tab with the new remarks and its line with the remarked lines" do
      Face.tab_label(Face::Tab::Remarks, true, 2, 1, 3).should eq "Remarks 3"
      Face.tab_label(Face::Tab::Remarks, false, 0, 1, 0).should eq "Remarks 0"
      Face.tab_line(Face::Tab::Remarks, 2, 1, 1, 2).should eq "2 lines with new remarks since you looked"
      Face.tab_line(Face::Tab::Remarks, 0, 0, 0, 1).should eq "1 line with new remarks since you looked"
    end

    it "writes a row's meta as who and when, then the quoted words and the new replies" do
      head, quoted = Face.remark_meta("burl-mcp on lenovo", "23Aug2026 14:34 UTC", "then note it", 3, 1000, &.size)
      head.should eq "burl-mcp on lenovo · 23Aug2026 14:34 UTC · "
      quoted.should eq "“then note it” · +2 replies"
      Face.remark_meta("a", "t", "only one", 1, 1000, &.size)[1].should eq "“only one”"
      Face.remark_meta("a", "t", "one reply", 2, 1000, &.size)[1].should eq "“one reply” · +1 reply"
      # A person's remark: the time alone.
      Face.remark_meta("", "23Aug2026 14:34 UTC", "w", 1, 1000, &.size)[0].should eq "23Aug2026 14:34 UTC · "
    end

    it "cuts the words inside the quotes to fit, keeping the replies, and flattens line breaks" do
      _, quoted = Face.remark_meta("a", "t", "then note it\nin HANDOFF under", 3, 24, &.size)
      quoted.should eq "“then not…” · +2 replies"
      quoted.size.should be <= 24
      Face.remark_meta("a", "t", "x\ny", 1, 1000, &.size)[1].should eq "“x y”"
    end
  end

  describe ".what_parts" do
    it "names each kind of change that happened, and leaves out the others" do
      Face.what_parts(1, 1, 1).should eq [{"+1 added", Face::Part::Added}, {"~1 changed", Face::Part::Changed}, {"-1 removed", Face::Part::Removed}]
      Face.what_parts(0, 1, 0).should eq [{"~1 changed", Face::Part::Changed}]
    end
  end

  describe ".open_marker" do
    it "reads '? N open', as U4 marks a note holding an unanswered question" do
      Face.open_marker(1).should eq "? 1 open"
      Face.open_marker(0).should be_nil
    end
  end
end

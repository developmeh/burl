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

  describe ".asked_label" do
    it "reads the UUIDv7 milliseconds the same way, and nothing without them" do
      at = Time.utc(2026, 11, 4, 19, 30, 0)
      Face.asked_label(at.to_unix_ms, nil, nil).should eq "asked #{Face.stamp(at)}"
      Face.asked_label(at.to_unix_ms, "14:32", "2026-08-23").should match(/\Aasked 23Aug2026 14:32 \S+\z/)
      Face.asked_label(nil, nil, nil).should eq ""
    end
  end

  describe ".count_line" do
    it "says notes changed and open questions, as U4's header does" do
      Face.count_line(true, 2, 1).should eq "2 notes changed · 1 open question"
      Face.count_line(true, 1, 3).should eq "1 note changed · 3 open questions"
    end

    it "says open questions alone with tracking off, as U12c does" do
      Face.count_line(false, 0, 1).should eq "1 open question"
      Face.count_line(false, 0, 2).should eq "2 open questions"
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

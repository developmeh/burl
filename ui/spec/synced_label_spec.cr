require "./spec_helper"
require "../src/burl_ui/synced_label"

# Serve's "last synced" words (plan 411 backlog, PAIR), specced rather than
# only photographed: the render harness pins one day and one clock, so no
# golden can show a sync on either side of midnight at once. The words are
# burl-coordinator's ruling of 2026-11-29 (the AC's "yesterday HH:MM"
# option): "HH:MM today", then "yesterday HH:MM", then "Nov 27 HH:MM".
private alias Label = Burl::UI::SyncedLabel

private def sl_ny : Time::Location
  Time::Location.load("America/New_York")
end

private def sl_at(y, mo, d, h, mi) : Time
  Time.local(y, mo, d, h, mi, 0, location: sl_ny)
end

describe Burl::UI::SyncedLabel do
  it "says today for a sync earlier the same day" do
    Label.text(sl_at(2026, 11, 29, 0, 5), sl_at(2026, 11, 29, 23, 59), sl_ny).should eq("00:05 today")
  end

  # The bug: a sync at 23:50 read "today" at 00:10.
  it "says yesterday for a sync before local midnight, read just after it" do
    Label.text(sl_at(2026, 11, 28, 23, 50), sl_at(2026, 11, 29, 0, 10), sl_ny).should eq("yesterday 23:50")
  end

  it "says yesterday across a year boundary" do
    Label.text(sl_at(2026, 12, 31, 23, 50), sl_at(2027, 1, 1, 0, 10), sl_ny).should eq("yesterday 23:50")
  end

  it "names the date for a sync two or more days back in the same year" do
    Label.text(sl_at(2026, 11, 27, 9, 5), sl_at(2026, 11, 29, 0, 10), sl_ny).should eq("Nov 27 09:05")
  end

  it "names the year for a sync in an earlier year that is not yesterday" do
    Label.text(sl_at(2026, 12, 30, 23, 50), sl_at(2027, 1, 1, 0, 10), sl_ny).should eq("Dec 30 2026 23:50")
  end

  # Local days, not 24-hour spans: the day after a DST change is 23 or
  # 25 hours long, and a sync on it is still "yesterday".
  it "counts local calendar days across a daylight-saving change" do
    Label.text(sl_at(2026, 11, 1, 0, 30), sl_at(2026, 11, 2, 0, 10), sl_ny).should eq("yesterday 00:30")
  end

  it "names the date, with its year, for a sync dated after now" do
    Label.text(sl_at(2026, 11, 30, 8, 0), sl_at(2026, 11, 29, 0, 10), sl_ny).should eq("Nov 30 2026 08:00")
  end
end

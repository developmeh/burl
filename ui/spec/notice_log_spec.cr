require "./spec_helper"
require "../src/burl_ui/notice_log"

# The History of notices keeps this session's footer notices, newest
# first, and no more than 50 (plan 285 SLICE 4, ruled 2026-11-24).
describe Burl::UI::NoticeLog do
  it "starts empty" do
    Burl::UI::NoticeLog.new.empty?.should be_true
  end

  it "puts the newest notice first, with the time it was said" do
    log = Burl::UI::NoticeLog.new
    log.record("Pairing rejected", "14:31:09")
    log.record("Held fork forgotten", "14:32:58")
    log.entries.map(&.text).should eq ["Held fork forgotten", "Pairing rejected"]
    log.entries.first.at.should eq "14:32:58"
  end

  it "keeps the last 50 and drops the oldest" do
    log = Burl::UI::NoticeLog.new
    51.times { |i| log.record("notice #{i}", "00:00:00") }
    log.entries.size.should eq 50
    log.entries.first.text.should eq "notice 50"
    log.entries.last.text.should eq "notice 1"
  end
end

require "./spec_helper"
require "../src/burl_ui/seen_dwell"

# Plan 409 slice 4, Paul's dwell (2026-10-14): a leave counts as a look
# only after `SeenDwell::SECONDS` open. The clock is pinned by ticking it
# with exact seconds, as the app's frames and a script's `wait:` do.
describe Burl::UI::SeenDwell do
  it "does not count a note left before the dwell, and counts one left after it" do
    dwell = Burl::UI::SeenDwell.new
    dwell.arrive(7_i64)
    dwell.tick(1.99)
    dwell.looked?(7_i64).should be_false
    dwell.tick(0.01)
    dwell.looked?(7_i64).should be_true
  end

  it "starts the time again for each note that arrives, so passing one is not looking at it" do
    dwell = Burl::UI::SeenDwell.new
    dwell.arrive(7_i64)
    dwell.tick(5.0)
    dwell.arrive(8_i64) # arrowed on
    dwell.tick(0.3)
    dwell.looked?(8_i64).should be_false
    # And time spent on one note is never another's.
    dwell.looked?(7_i64).should be_false
  end

  it "keeps the time when the same note arrives again, as a reload after an outside write does" do
    dwell = Burl::UI::SeenDwell.new
    dwell.arrive(7_i64)
    dwell.tick(1.5)
    dwell.arrive(7_i64)
    dwell.tick(0.5)
    dwell.looked?(7_i64).should be_true
  end

  it "forgets the time on reset, so a note with the same id arriving next starts from nothing" do
    dwell = Burl::UI::SeenDwell.new
    dwell.arrive(1_i64)
    dwell.tick(5.0)
    dwell.looked?(1_i64).should be_true # the premise
    dwell.reset!
    dwell.arrive(1_i64) # a different file's note 1
    dwell.tick(0.5)
    dwell.looked?(1_i64).should be_false
  end

  it "counts nothing before any note has arrived, however long it has run" do
    dwell = Burl::UI::SeenDwell.new
    dwell.tick(60.0)
    dwell.looked?(7_i64).should be_false
  end
end

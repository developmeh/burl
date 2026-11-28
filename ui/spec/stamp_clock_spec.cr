require "./spec_helper"
require "../src/burl_ui/stamp_clock"

# Plan 1857 S1b: the clock a stamp's shader reads. Pure, so specced here.
describe Burl::UI::StampClock do
  describe ".duration" do
    it "reads the duration a shader declares in a comment line of its own" do
      source = "#version 330\n// burl: duration 2.5\nvoid main() {}\n"
      Burl::UI::StampClock.duration(source).should eq(2.5)
    end

    it "takes the first declaration, and an integer one" do
      Burl::UI::StampClock.duration("// burl: duration 3\n// burl: duration 9\n").should eq(3.0)
    end

    it "falls back to the default with no declaration, or one that is not a line of its own" do
      Burl::UI::StampClock.duration("void main() {}").should eq(Burl::UI::StampClock::DEFAULT_DURATION)
      Burl::UI::StampClock.duration("float x; // burl: duration 4\n").should eq(Burl::UI::StampClock::DEFAULT_DURATION)
    end

    it "keeps a declaration inside 0.1 to 60 seconds" do
      Burl::UI::StampClock.duration("// burl: duration 0\n").should eq(0.1)
      Burl::UI::StampClock.duration("// burl: duration 9000\n").should eq(60.0)
    end
  end

  describe ".frame_for" do
    delays = [0.1, 0.5, 0.2]

    it "shows the frame whose span of the cumulative delays holds the time" do
      Burl::UI::StampClock.frame_for(0.0, delays).should eq(0)
      Burl::UI::StampClock.frame_for(0.09, delays).should eq(0)
      Burl::UI::StampClock.frame_for(0.1, delays).should eq(1)
      Burl::UI::StampClock.frame_for(0.59, delays).should eq(1)
      Burl::UI::StampClock.frame_for(0.6, delays).should eq(2)
    end

    it "rests on the last frame at and past the sum of the delays" do
      Burl::UI::StampClock.frame_for(0.8, delays).should eq(2)
      Burl::UI::StampClock.frame_for(99.0, delays).should eq(2)
    end

    it "shows frame 0 of a still, which has no delays" do
      Burl::UI::StampClock.frame_for(3.0, [] of Float64).should eq(0)
    end

    it "rests a finished once-sticker on its last frame, through #read" do
      clock = Burl::UI::StampClock.new
      clock.read("G", "once", 10.0, delays.sum)
      reading = clock.read("G", "once", 20.0, delays.sum)
      reading.running.should be_false
      Burl::UI::StampClock.frame_for(reading.time.to_f64, delays).should eq(2)
    end

    it "loops a perpetual sticker back to frame 0, through #read" do
      clock = Burl::UI::StampClock.new
      clock.read("G", "perpetual", 10.0, delays.sum)
      reading = clock.read("G", "perpetual", 10.85, delays.sum)
      Burl::UI::StampClock.frame_for(reading.time.to_f64, delays).should eq(0)
    end
  end

  describe "#read" do
    it "starts a once-stamp at its first reading and plays it up to the duration" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(0f32, true))
      clock.read("L", "once", 11.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(1f32, true))
    end

    it "rests a once-stamp on its last frame at the duration and after, no longer running" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.read("L", "once", 12.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(2f32, false))
      clock.read("L", "once", 500.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(2f32, false))
    end

    it "does not replay a once-stamp that stays on screen" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.settle!(Set{"L"})
      clock.settle!(Set{"L"})
      clock.read("L", "once", 30.0, 2.0).running.should be_false
    end
    it "wraps a perpetual stamp at the duration, always running" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "perpetual", 10.0, 2.0)
      clock.read("L", "perpetual", 11.5, 2.0).should eq(Burl::UI::StampClock::Reading.new(1.5f32, true))
      clock.read("L", "perpetual", 12.5, 2.0).should eq(Burl::UI::StampClock::Reading.new(0.5f32, true))
    end

    it "keys the start by lineage, so a follow row does not replay a stamp" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      # The same lineage on another row, later: still finished.
      clock.read("L", "once", 20.0, 2.0).running.should be_false
      # Another stamp starts on its own first reading.
      clock.read("M", "once", 20.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(0f32, true))
    end

    it "forgets every start on clear" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.clear
      clock.started?("L").should be_false
      clock.read("L", "once", 50.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(0f32, true))
    end

    it "never reads a negative age when elapsed goes backwards" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.read("L", "once", 5.0, 2.0).time.should eq(0f32)
    end
  end

  # Paul, 2026-11-27: "If I add the green check and then navigate away and
  # back it plays once again", and "scrolling would reply it when it first
  # enters the screen".
  describe "#settle!" do
    it "replays a once-stamp that left the screen and came back" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.settle!(Set{"L"})
      clock.settle!(Set(String).new) # another note, or scrolled away
      clock.started?("L").should be_false
      clock.read("L", "once", 30.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(0f32, true))
      clock.read("L", "once", 31.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(1f32, true))
    end

    it "forgets only the stamps that left, not the ones still shown" do
      clock = Burl::UI::StampClock.new
      clock.read("L", "once", 10.0, 2.0)
      clock.read("M", "once", 10.0, 2.0)
      clock.settle!(Set{"L", "M"})
      clock.settle!(Set{"M"})
      clock.started?("L").should be_false
      clock.started?("M").should be_true
      clock.read("M", "once", 30.0, 2.0).running.should be_false
    end

    it "leaves a stamp it never saw on screen alone (a below-the-fold stamp starts when it first scrolls in)" do
      clock = Burl::UI::StampClock.new
      clock.settle!(Set(String).new)
      clock.settle!(Set(String).new)
      clock.started?("L").should be_false
      clock.read("L", "once", 50.0, 2.0).should eq(Burl::UI::StampClock::Reading.new(0f32, true))
    end

    it "leaves keys that are not page stamps alone, as a panel tile's" do
      clock = Burl::UI::StampClock.new
      clock.read("tile:fire", "perpetual", 10.0, 2.0)
      clock.settle!(Set(String).new)
      clock.started?("tile:fire").should be_true
    end
  end
end

require "./spec_helper"
require "../src/burl_ui/text_adapt"

# Plan 1857 TEXT-ADAPT (Paul, 2026-12-05): the letters change color, the
# ground is drawn as its shader wrote it. Each line is worked out against
# the average of the ground behind it, smoothed with the lines around it,
# and neighboring lines differ by no more than 1.5:1.

private FILL  = Burl::UI::Theme::RGB.new(245, 245, 245)
private BODY  = Burl::UI::Theme::RGB.new(80, 80, 80)
private MUTED = Burl::UI::Theme::RGB.new(130, 130, 130)
private LINE  = 22

# A pane 200 wide and 10 lines tall, each line one flat grey, as sRGB bytes.
private def pane_of(greys : Array(Int32)) : Burl::UI::GroundProfile
  lum = greys.map { |g| Burl::UI::Theme::RGB.to_linear(g.to_u8) }
  Burl::UI::GroundProfile.new(0, 0, 200, greys.size * LINE, 1, greys.size, lum)
end

private def ink(profile, line : Int32, color = BODY, cap = 4.5) : Burl::UI::Theme::RGB
  Burl::UI::TextAdapt.ink_for(color, FILL, 10, 150, line * LINE, LINE, profile, cap)
end

describe Burl::UI::GroundProfile do
  it "averages the cells a rectangle covers, and is nil outside the pane" do
    p = Burl::UI::GroundProfile.new(100, 50, 40, 20, 2, 2, [0.1, 0.3, 0.5, 0.7])
    p.average(100, 140, 50, 70).not_nil!.should be_close(0.4, 1e-9)
    p.average(100, 120, 50, 60).not_nil!.should be_close(0.1, 1e-9)
    p.average(0, 10, 0, 10).should be_nil
  end
end

describe Burl::UI::TextAdapt do
  it "leaves the ink exactly as it is over a ground it already reads on" do
    ink(pane_of([240] * 10), 4).should eq(BODY)
  end

  it "darkens body text over a mid ground until it keeps 4.5:1 against the line" do
    profile = pane_of([150] * 10)
    got = ink(profile, 4)
    got.luminance.should be < BODY.luminance
    got.contrast(Burl::UI::Theme::RGB.new(150, 150, 150)).should be >= 4.45
  end

  it "turns body text light over a dark ground" do
    got = ink(pane_of([30] * 10), 4)
    got.luminance.should be > Burl::UI::Theme::RGB.new(30, 30, 30).luminance
    got.contrast(Burl::UI::Theme::RGB.new(30, 30, 30)).should be >= 4.45
  end

  it "keeps done tasks quieter than open ones, on a light ground and on a dark one" do
    [150, 30].each do |grey|
      ground = Burl::UI::Theme::RGB.new(grey.to_u8, grey.to_u8, grey.to_u8)
      profile = pane_of([grey] * 10)
      ink(profile, 4, MUTED).contrast(ground).should be < ink(profile, 4).contrast(ground)
    end
  end

  it "holds a line within 1.5:1 of its neighbors where the ground changes sharply" do
    profile = pane_of([240, 240, 240, 240, 240, 25, 25, 25, 25, 25])
    a = ink(profile, 4)
    b = ink(profile, 5)
    ratio = (Math.max(a.luminance, b.luminance) + 0.05) / (Math.min(a.luminance, b.luminance) + 0.05)
    ratio.should be <= 1.5 + 0.02
  end

  it "holds every pair of neighboring lines within 1.5:1, whatever the ink and however sharp the edge" do
    black = Burl::UI::Theme::RGB.new(0, 0, 0)
    [[255] * 5 + [0] * 5, [0] * 5 + [255] * 5, [255, 0, 255, 0, 255, 0, 255, 0, 255, 0], [240, 240, 25, 25, 240, 240, 25, 25, 240, 240]].each do |greys|
      profile = pane_of(greys)
      [BODY, MUTED, black].each do |color|
        lums = (0...greys.size).map { |i| ink(profile, i, color).luminance }
        lums.each_cons_pair do |a, b|
          ((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)).should be <= 1.5 + 0.02
        end
      end
    end
  end

  it "reaches full contrast a few lines into a dark band" do
    profile = pane_of([240, 240, 25, 25, 25, 25, 25, 25, 25, 25])
    ink(profile, 7).contrast(Burl::UI::Theme::RGB.new(25, 25, 25)).should be >= 4.45
  end
end

# Plan 1857 TEXT-ADAPT-N (Paul, 2026-12-05, answer (b)): an animated
# ground is read back once in N drawn frames, not every frame; a still
# ground once per change.
private def measured_frames(schedule, keys : Array(String), animated : Bool) : Array(Int32)
  keys.each_with_index.compact_map do |(key, frame)|
    next unless schedule.frame_drawn?("page", key, animated)
    schedule.measured!("page", key)
    frame
  end.to_a
end

describe Burl::UI::TextAdapt::MeasureSchedule do
  it "measures an animated ground once in every N drawn frames" do
    s = Burl::UI::TextAdapt::MeasureSchedule.new(4)
    measured_frames(s, ["a"] * 12, animated: true).should eq [0, 4, 8]
  end

  it "measures a still ground once, and again only when it changes" do
    s = Burl::UI::TextAdapt::MeasureSchedule.new(4)
    measured_frames(s, ["a"] * 5 + ["b"] * 7, animated: false).should eq [0, 5]
  end

  it "measures an animated ground at once when its rectangle or source changes" do
    s = Burl::UI::TextAdapt::MeasureSchedule.new(4)
    measured_frames(s, ["a"] * 6 + ["b"] * 6, animated: true).should eq [0, 4, 6, 10]
  end

  it "tries again next frame when a measure did not happen" do
    s = Burl::UI::TextAdapt::MeasureSchedule.new(4)
    s.frame_drawn?("page", "a", true).should be_true
    s.frame_drawn?("page", "a", true).should be_true
    s.measured!("page", "a")
    s.frame_drawn?("page", "a", true).should be_false
  end

  it "keeps each region's count apart" do
    s = Burl::UI::TextAdapt::MeasureSchedule.new(2)
    s.frame_drawn?("tree", "t", true).should be_true
    s.measured!("tree", "t")
    s.frame_drawn?("page", "p", true).should be_true
  end

  it "is what the app measures with, at more than one frame in one" do
    (Burl::UI::TextAdapt::ANIMATED_MEASURE_EVERY > 1).should be_true
  end
end

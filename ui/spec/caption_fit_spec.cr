require "./spec_helper"
require "../src/burl_ui/caption_fit"

# Plan 1857 S1d step 6: how a caption fits its band. The fake font is
# half its size wide per character, so widths are easy to reason about.
private def fit(caption : String, width : Int32)
  Burl::UI::CaptionFit.fit(caption, width) { |text, size| text.size * size // 2 }
end

describe Burl::UI::CaptionFit do
  it "draws a caption that fits at the starting size" do
    # "ship it" is 7 characters: 7 * 13 / 2 = 45 px at 13.
    fit("ship it", 66).should eq(Burl::UI::CaptionFit::Fit.new("ship it", 13))
  end

  it "shrinks a caption a point at a time until it fits" do
    # 14 characters: 91 px at 13, 63 px at 9, 70 px at 10.
    fit("me, reading it", 66).should eq(Burl::UI::CaptionFit::Fit.new("me, reading it", 9))
  end

  it "cuts a caption that does not fit at the floor, and ends it with ..." do
    # At 8 a character is 4 px, so 66 px holds 16: 13 kept plus "...".
    fitted = fit("me, reading the diff on a Friday", 66).not_nil!
    fitted.size.should eq(Burl::UI::CaptionFit::FLOOR)
    fitted.text.should eq("me, reading t...")
  end

  it "does not leave a space before the ..." do
    # 12 kept would end "me, reading " -- trimmed to "me, reading".
    fit("me, reading the diff", 60).not_nil!.text.should eq("me, reading...")
  end

  it "draws nothing for an empty or blank caption, or a band with no width" do
    fit("", 66).should be_nil
    fit("   ", 66).should be_nil
    fit("ship it", 0).should be_nil
  end

  it "keeps a caption to one line of at most 60 characters" do
    Burl::UI::CaptionFit.clean("two\nlines\there").should eq("two lines here")
    Burl::UI::CaptionFit.clean("x" * 80).size.should eq(60)
  end
end

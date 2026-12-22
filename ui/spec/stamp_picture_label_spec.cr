require "./spec_helper"
require "../src/burl_ui/stamp_picture_label"

# Plan 1857 S1d, frames pic-4 and pic-5: the words around a picture sticker.
describe Burl::UI::StampPictureLabel do
  it "names a still with its size in whole kilobytes, as pic-4 drew it" do
    Burl::UI::StampPictureLabel.still("team-offsite", 38 * 1024 + 200).should eq("team-offsite - your picture (38 KB)")
  end

  it "never says a still is 0 KB" do
    Burl::UI::StampPictureLabel.kilobytes(10).should eq(1)
  end

  it "names a GIF with its frame count, as pic-5 drew it, and one frame as one" do
    Burl::UI::StampPictureLabel.gif("side-eye", 8).should eq("side-eye - your GIF, 8 frames")
    Burl::UI::StampPictureLabel.gif("still", 1).should eq("still - your GIF, 1 frame")
  end

  it "keeps a free name, and numbers a taken one past every number taken" do
    taken = Set{"a.gif", "a (2).gif"}
    Burl::UI::StampPictureLabel.free_name("b.gif", taken).should eq("b.gif")
    Burl::UI::StampPictureLabel.free_name("a.gif", taken).should eq("a (3).gif")
  end

  it "gives a stored picture's control character as -, which a new attachment's name cannot have" do
    Burl::UI::StampPictureLabel.free_name("a\tb.gif", Set(String).new).should eq("a-b.gif")
    Burl::UI::StampPictureLabel.free_name("a\tb.gif", Set{"a-b.gif"}).should eq("a-b (2).gif")
  end
end

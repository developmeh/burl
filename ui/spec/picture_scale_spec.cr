require "./spec_helper"
require "../src/burl_ui/picture_scale"

describe Burl::UI::PictureScale do
  it "leaves a picture that fits alone, and never makes one larger" do
    Burl::UI::PictureScale.fit(512, 512).should eq({512, 512})
    Burl::UI::PictureScale.fit(100, 40).should eq({100, 40})
    Burl::UI::PictureScale.fit(1, 1).should eq({1, 1})
  end

  it "scales the longer side to 512 and keeps the shape" do
    Burl::UI::PictureScale.fit(4000, 3000).should eq({512, 384})
    Burl::UI::PictureScale.fit(3000, 4000).should eq({384, 512})
    Burl::UI::PictureScale.fit(1024, 1024).should eq({512, 512})
    Burl::UI::PictureScale.fit(513, 513).should eq({512, 512})
  end

  it "is scaled when either side is over, not only the first" do
    Burl::UI::PictureScale.fit(200, 1000).should eq({102, 512})
    Burl::UI::PictureScale.fit(1000, 200).should eq({512, 102})
  end

  it "rounds to the nearest pixel and does not cut off the fraction" do
    Burl::UI::PictureScale.fit(1000, 335).should eq({512, 172})
    Burl::UI::PictureScale.fit(335, 1000).should eq({172, 512})
  end

  it "keeps a very thin picture at least one pixel on its short side" do
    Burl::UI::PictureScale.fit(10_000, 3).should eq({512, 1})
    Burl::UI::PictureScale.fit(3, 10_000).should eq({1, 512})
  end

  it "answers whether a picture fits" do
    Burl::UI::PictureScale.fits?(512, 512).should be_true
    Burl::UI::PictureScale.fits?(513, 10).should be_false
    Burl::UI::PictureScale.fits?(10, 513).should be_false
  end

  it "takes another limit" do
    Burl::UI::PictureScale.fit(400, 200, 256).should eq({256, 128})
  end
end

require "./spec_helper"
require "../src/burl_ui/picture_atlas"

# Plan 1857 S1d step 4: where a GIF's frames sit in its one texture.
describe Burl::UI::PictureAtlas do
  describe ".grid" do
    it "lays the cap, 60 frames, in 8 by 8 cells" do
      Burl::UI::PictureAtlas.grid(60).should eq({8, 8})
    end

    it "uses the fewest rows that hold the frames" do
      Burl::UI::PictureAtlas.grid(8).should eq({3, 3})
      Burl::UI::PictureAtlas.grid(9).should eq({3, 3})
      Burl::UI::PictureAtlas.grid(10).should eq({4, 3})
      Burl::UI::PictureAtlas.grid(2).should eq({2, 1})
    end

    it "is one cell for a still, and never zero" do
      Burl::UI::PictureAtlas.grid(1).should eq({1, 1})
      Burl::UI::PictureAtlas.grid(0).should eq({1, 1})
    end
  end

  describe ".cell" do
    it "fits a frame into 256 by 256, keeping its shape, and never enlarges it" do
      Burl::UI::PictureAtlas.cell(480, 270).should eq({256, 144})
      Burl::UI::PictureAtlas.cell(96, 96).should eq({96, 96})
    end
  end

  describe ".frame_rect" do
    it "counts frames row by row from the top left" do
      Burl::UI::PictureAtlas.frame_rect(0, 8, 256, 256).should eq({0, 0, 256, 256})
      Burl::UI::PictureAtlas.frame_rect(7, 8, 256, 256).should eq({1792, 0, 256, 256})
      Burl::UI::PictureAtlas.frame_rect(8, 8, 256, 256).should eq({0, 256, 256, 256})
      Burl::UI::PictureAtlas.frame_rect(59, 8, 256, 256).should eq({768, 1792, 256, 256})
    end
  end

  describe ".bytes" do
    it "costs 16 MiB at the cap" do
      Burl::UI::PictureAtlas.size(60, 256, 256).should eq({2048, 2048})
      Burl::UI::PictureAtlas.bytes(60, 256, 256).should eq(16_i64 * 1024 * 1024)
    end

    it "costs a small bundled sticker little" do
      Burl::UI::PictureAtlas.bytes(8, 96, 96).should eq(288_i64 * 288 * 4)
    end
  end
end

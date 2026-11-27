require "./spec_helper"
require "../src/burl_ui/picture_caps"

# A GIF of `frames` frames: header, then a minimal frame each, then the
# trailer (the delay parser decodes no pixels, so nothing in a frame is LZW).
private def pc_gif(frames : Int32, pad_to : Int32 = 0) : Bytes
  io = IO::Memory.new
  io.write "GIF89a".to_slice
  io.write Bytes[1, 0, 1, 0, 0, 0, 0]
  frames.times { io.write Bytes[0x21, 0xF9, 4, 0, 10, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 0x01, 0] }
  io.write_byte(0x3B_u8)
  io.write Bytes.new(pad_to - io.size) if pad_to > io.size
  io.to_slice
end

private PC_PNG  = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0]
private PC_JPEG = Bytes[0xFF, 0xD8, 0xFF, 0xE0, 0, 0]
private PC_BMP  = Bytes[0x42, 0x4D, 0, 0]

describe Burl::UI::PictureCaps do
  describe ".format" do
    it "names the four formats from their first bytes" do
      Burl::UI::PictureCaps.format(PC_PNG).should eq(Burl::UI::PictureCaps::Format::Png)
      Burl::UI::PictureCaps.format(PC_JPEG).should eq(Burl::UI::PictureCaps::Format::Jpeg)
      Burl::UI::PictureCaps.format(PC_BMP).should eq(Burl::UI::PictureCaps::Format::Bmp)
      Burl::UI::PictureCaps.format(pc_gif(1)).should eq(Burl::UI::PictureCaps::Format::Gif)
    end

    it "names nothing for text, an empty file or a short one" do
      Burl::UI::PictureCaps.format("just words".to_slice).should be_nil
      Burl::UI::PictureCaps.format(Bytes.new(0)).should be_nil
      Burl::UI::PictureCaps.format(Bytes[0x89, 0x50]).should be_nil
    end
  end

  describe ".refusal" do
    it "adds a still of any size, since it is scaled on add" do
      big = Bytes.new(40 * 1024 * 1024)
      PC_JPEG.copy_to(big)
      Burl::UI::PictureCaps.refusal("photo.jpg", big).should be_nil
      Burl::UI::PictureCaps.refusal("a.png", PC_PNG).should be_nil
      Burl::UI::PictureCaps.refusal("a.bmp", PC_BMP).should be_nil
    end

    it "refuses what is not an image, naming the file" do
      Burl::UI::PictureCaps.refusal("notes.txt", "hello".to_slice).should eq("picture not added: notes.txt could not be read as an image")
    end

    it "adds a GIF of 60 frames and refuses one of 61 with the frame line" do
      Burl::UI::PictureCaps.refusal("a.gif", pc_gif(60)).should be_nil
      Burl::UI::PictureCaps.refusal("long.gif", pc_gif(61)).should eq("picture not added: long.gif has more than 60 frames")
    end

    it "adds a GIF of exactly 1 MiB and refuses one a byte over with the size line" do
      Burl::UI::PictureCaps.refusal("a.gif", pc_gif(2, pad_to: 1024 * 1024)).should be_nil
      Burl::UI::PictureCaps.refusal("big.gif", pc_gif(2, pad_to: 1024 * 1024 + 1)).should eq("picture not added: big.gif is over 1 MiB")
    end

    it "gives the size line before the frame line when a GIF is over both" do
      Burl::UI::PictureCaps.refusal("both.gif", pc_gif(61, pad_to: 1024 * 1024 + 1)).should eq("picture not added: both.gif is over 1 MiB")
    end

    it "refuses a GIF that holds no frame as unreadable" do
      Burl::UI::PictureCaps.refusal("empty.gif", pc_gif(0)).should eq("picture not added: empty.gif could not be read as an image")
    end

    it "says the same words for a still that named itself and then would not decode" do
      Burl::UI::PictureCaps.unreadable("bad.png").should eq("picture not added: bad.png could not be read as an image")
    end
  end
end

require "./spec_helper"
require "../src/burl_ui/gif_delays"

# Hand-made GIFs: the parser decodes no pixels, so a frame's image data is
# the smallest well-formed chain of sub-blocks and nothing in it is LZW.
private def gd_header(global_table : Bool = false) : Bytes
  io = IO::Memory.new
  io.write "GIF89a".to_slice
  io.write_bytes(1_u16, IO::ByteFormat::LittleEndian)
  io.write_bytes(1_u16, IO::ByteFormat::LittleEndian)
  io.write_byte(global_table ? 0x80_u8 : 0_u8) # a table of 2 colours when present
  io.write_byte(0_u8)
  io.write_byte(0_u8)
  io.write Bytes[0, 0, 0, 255, 255, 255] if global_table
  io.to_slice
end

private def gd_frame(delay : Int32?, local_table : Bool = false) : Bytes
  io = IO::Memory.new
  io.write Bytes[0x21, 0xF9, 4, 0, (delay & 0xFF).to_u8, (delay >> 8).to_u8, 0, 0] if delay
  io.write Bytes[0x2C, 0, 0, 0, 0, 1, 0, 1, 0, local_table ? 0x80_u8 : 0_u8]
  io.write Bytes[0, 0, 0, 255, 255, 255] if local_table
  io.write Bytes[2, 2, 0x44, 0x01, 0] # the LZW minimum code size, then one sub-block
  io.to_slice
end

private def gd_gif(*parts : Bytes, header : Bytes = gd_header, trailer : Bool = true) : Bytes
  io = IO::Memory.new
  io.write header
  parts.each { |part| io.write part }
  io.write_byte(0x3B_u8) if trailer
  io.to_slice
end

private NETSCAPE = Bytes[0x21, 0xFF, 11, 0x4E, 0x45, 0x54, 0x53, 0x43, 0x41, 0x50, 0x45, 0x32, 0x2E, 0x30, 3, 1, 0, 0, 0]
private COMMENT  = Bytes[0x21, 0xFE, 5, 0x68, 0x65, 0x6C, 0x6C, 0x6F, 0]

describe Burl::UI::GifDelays do
  it "reads each frame's delay in hundredths of a second, in file order" do
    gif = gd_gif(gd_frame(5), gd_frame(10), gd_frame(100), gd_frame(300))
    Burl::UI::GifDelays.read(gif).not_nil!.delays.should eq([0.05, 0.1, 1.0, 3.0])
  end

  it "plays a delay of 0 or 1 hundredth as a tenth of a second" do
    gif = gd_gif(gd_frame(0), gd_frame(1), gd_frame(2))
    Burl::UI::GifDelays.read(gif).not_nil!.delays.should eq([0.1, 0.1, 0.02])
  end

  it "gives a frame with no extension a tenth of a second" do
    gif = gd_gif(gd_frame(nil), gd_frame(30), gd_frame(nil))
    Burl::UI::GifDelays.read(gif).not_nil!.delays.should eq([0.1, 0.3, 0.1])
  end

  it "reads past the NETSCAPE loop extension and a comment, and ignores the loop count" do
    gif = gd_gif(NETSCAPE, gd_frame(20), COMMENT, gd_frame(30))
    result = Burl::UI::GifDelays.read(gif).not_nil!
    result.delays.should eq([0.2, 0.3])
    result.frames.should eq(2)
    result.total.should be_close(0.5, 1e-9)
  end

  it "reads past a global colour table and a local one" do
    gif = gd_gif(gd_frame(7, local_table: true), gd_frame(9), header: gd_header(global_table: true))
    Burl::UI::GifDelays.read(gif).not_nil!.delays.should eq([0.07, 0.09])
  end

  it "answers nil for something that is not a GIF" do
    Burl::UI::GifDelays.read("not a gif at all, just text".to_slice).should be_nil
    Burl::UI::GifDelays.read(Bytes.new(0)).should be_nil
    Burl::UI::GifDelays.read(Bytes[0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 0, 0, 0, 0, 0]).should be_nil
  end

  it "keeps the frames that were whole when the file is cut short" do
    full = gd_gif(gd_frame(5), gd_frame(10), gd_frame(15))
    # Cut inside the third frame's image data, and again inside its extension.
    Burl::UI::GifDelays.read(full[0, full.size - 4]).not_nil!.delays.should eq([0.05, 0.1])
    Burl::UI::GifDelays.read(full[0, full.size - 17]).not_nil!.delays.should eq([0.05, 0.1])
  end

  it "has no frames in a GIF that holds none" do
    Burl::UI::GifDelays.read(gd_gif(Bytes.new(0))).not_nil!.frames.should eq(0)
  end

  describe ".for_frames" do
    it "gives the file's delays when the decoder found the same number of frames" do
      gif = gd_gif(gd_frame(5), gd_frame(50))
      Burl::UI::GifDelays.for_frames(gif, 2).should eq([0.05, 0.5])
    end

    it "falls back to a tenth of a second a frame when the counts disagree" do
      gif = gd_gif(gd_frame(5), gd_frame(50))
      Burl::UI::GifDelays.for_frames(gif, 3).should eq([0.1, 0.1, 0.1])
      Burl::UI::GifDelays.for_frames("nope".to_slice, 2).should eq([0.1, 0.1])
    end
  end
end

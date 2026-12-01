require "./spec_helper"
require "compress/zlib"
require "digest/crc32"
require "../src/burl_ui/texture_cache"
require "../src/burl_ui/picture_still"

# Runs the block with the decoder counted, and answers how many times it was
# reached. A refused image never reaches GL, so no window is needed.
private def tc_decodes(& : ->) : Int32
  count = 0
  real = Burl::UI::ImageDecode.loader
  Burl::UI::ImageDecode.loader = ->(hint : String, raw : Bytes) {
    count += 1
    real.call(hint, raw)
  }
  begin
    yield
  ensure
    Burl::UI::ImageDecode.loader = real
  end
  count
end

private def tc_try(filename : String, bytes : Bytes) : Burl::UI::ImageEntry
  Burl::UI::TextureCache.new.get(tc_attachment(filename)) { bytes }
end

private def tc_attachment(filename : String) : Burl::Attachment
  Burl::Attachment.new(Burl::Attachment::Kind::Sqlar, 1_i64, filename, nil, 100_i64, "2026-08-25 10:00:00")
end

private def tc_chunk(io : IO, kind : String, data : Bytes) : Nil
  io.write_bytes(data.size.to_u32, IO::ByteFormat::BigEndian)
  body = IO::Memory.new
  body << kind
  body.write data
  io.write body.to_slice
  io.write_bytes(Digest::CRC32.checksum(body.to_slice), IO::ByteFormat::BigEndian)
end

# A PNG that declares w by h. With `pixels` it carries one zlib stream of
# zeros, so it decodes; without, it is the signature and the IHDR alone,
# which is all a refusal on the header needs and costs nothing to build.
private def tc_png(w : Int32, h : Int32, pixels : Bool = true) : Bytes
  io = IO::Memory.new
  io.write Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  ihdr = IO::Memory.new
  ihdr.write_bytes(w.to_u32, IO::ByteFormat::BigEndian)
  ihdr.write_bytes(h.to_u32, IO::ByteFormat::BigEndian)
  ihdr.write Bytes[8, 0, 0, 0, 0]
  tc_chunk(io, "IHDR", ihdr.to_slice)
  if pixels
    raw = IO::Memory.new
    zero_row = Bytes.new(w + 1)
    h.times { raw.write zero_row }
    z = IO::Memory.new
    Compress::Zlib::Writer.open(z) { |zw| zw.write raw.to_slice }
    tc_chunk(io, "IDAT", z.to_slice)
    tc_chunk(io, "IEND", Bytes.empty)
  end
  io.to_slice
end

# A real file in `ext` from raylib's own encoder.
private def tc_exported(w : Int32, h : Int32, ext : String) : Bytes
  image = Raylib.gen_image_color(w, h, Raylib::Color.new(r: 10, g: 20, b: 30, a: 255))
  path = File.tempname("tc-spec", ext)
  begin
    raise "raylib could not write #{ext}" unless Raylib.export_image?(image, path)
    File.read(path).to_slice
  ensure
    Raylib.unload_image(image)
    File.delete?(path)
  end
end

# 18 bytes of TGA header declaring w by h, uncompressed 24-bit, and no pixels.
private def tc_tga_header(w : Int32, h : Int32) : Bytes
  b = Bytes.new(18)
  b[2] = 2_u8
  b[12] = (w & 0xFF).to_u8
  b[13] = (w >> 8).to_u8
  b[14] = (h & 0xFF).to_u8
  b[15] = (h >> 8).to_u8
  b[16] = 24_u8
  b
end

describe "TextureCache refuses on the header, before it decodes" do
  it "does not reach the decoder for a PNG that declares more than MAX_PIXELS" do
    result = nil
    n = tc_decodes { result = tc_try("huge.png", tc_png(8200, 8200, pixels: false)) }
    result.should eq(Burl::UI::ImageFailure::Undecodable)
    n.should eq(0)
  end

  it "does not reach the decoder for a TGA that declares more than MAX_PIXELS" do
    result = nil
    n = tc_decodes { result = tc_try("huge.tga", tc_tga_header(20000, 20000)) }
    result.should eq(Burl::UI::ImageFailure::Undecodable)
    n.should eq(0)
  end

  it "does not reach the decoder for a format whose header is not read" do
    result = nil
    n = tc_decodes { result = tc_try("flat.ktx", Bytes.new(64, 1_u8)) }
    result.should eq(Burl::UI::ImageFailure::Undecodable)
    n.should eq(0)
  end

  it "still reaches the decoder for an image under the cap (the control)" do
    tc_decodes { tc_try("small.png", tc_png(8, 8)) }.should eq(1)
    tc_decodes { tc_try("small.tga", tc_exported(8, 8, ".tga")) }.should eq(1)
  end
end

describe "PictureStill refuses on the header, before it decodes" do
  it "does not reach the decoder for a PNG that declares more than its MAX_PIXELS" do
    result = :unset
    n = tc_decodes { result = Burl::UI::PictureStill.prepare(tc_png(10100, 10100, pixels: false)) }
    result.should be_nil
    n.should eq(0)
  end

  it "still reaches the decoder for a small picture (the control)" do
    tc_decodes { Burl::UI::PictureStill.prepare(tc_png(8, 8)) }.should eq(1)
  end
end

describe "every decode in burl-ui goes through ImageDecode" do
  it "has no other call to the decoder in src/burl_ui" do
    src = File.expand_path("../src/burl_ui", __DIR__)
    Dir.glob(File.join(src, "**", "*.cr")).each do |path|
      next if File.basename(path) == "image_decode.cr"
      text = File.read(path)
      text.should_not contain("load_image_from_memory"), "#{path} decodes without ImageDecode"
      text.should_not contain("load_image_anim_from_memory") unless File.basename(path) == "app_stamp_picture_draw.cr"
    end
  end

  it "keeps the stamp picture's GIF atlas behind a header check" do
    text = File.read(File.expand_path("../src/burl_ui/app_stamp_picture_draw.cr", __DIR__))
    text.should contain("ImageDecode.load(picture_extension(bytes)")
    text.index("ImageHeader.dimensions(bytes)").not_nil!.should be < text.index("load_image_anim_from_memory").not_nil!
  end
end

describe Burl::UI::ImageHeader do
  it "reads the declared size of each of the four formats" do
    Burl::UI::ImageHeader.dimensions(tc_png(7, 5)).should eq({7_i64, 5_i64})

    # JPEG: SOI, an APP0 segment to skip, then SOF0 (height 300, width 400).
    jpeg = Bytes[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
      0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x01, 0x2C, 0x01, 0x90, 0x01, 0x01, 0x11, 0x00]
    Burl::UI::ImageHeader.dimensions(jpeg).should eq({400_i64, 300_i64})

    # BMP, BITMAPINFOHEADER: width 640, height -480 (top-down).
    bmp = Bytes.new(54)
    bmp[0] = 0x42_u8
    bmp[1] = 0x4D_u8
    bmp[14] = 40_u8
    bmp[18] = 0x80_u8
    bmp[19] = 0x02_u8
    h = (-480).to_u32!
    4.times { |i| bmp[22 + i] = ((h >> (8 * i)) & 0xFF).to_u8 }
    Burl::UI::ImageHeader.dimensions(bmp).should eq({640_i64, 480_i64})

    # GIF: logical screen 30000 by 20000.
    gif = Bytes[0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x30, 0x75, 0x20, 0x4E, 0, 0, 0]
    Burl::UI::ImageHeader.dimensions(gif).should eq({30000_i64, 20000_i64})
  end

  it "answers nil for bytes that name no format, and for a cut-short header" do
    Burl::UI::ImageHeader.dimensions("not an image".to_slice).should be_nil
    Burl::UI::ImageHeader.dimensions(tc_png(7, 5)[0, 20]).should be_nil
    Burl::UI::ImageHeader.dimensions(Bytes[0xFF, 0xD8, 0xFF]).should be_nil
  end

  it "reads the size from files raylib itself wrote, by extension" do
    {".png", ".bmp", ".jpg", ".tga", ".qoi"}.each do |ext|
      Burl::UI::ImageHeader.dimensions(tc_exported(37, 21, ext), ext).should eq({37_i64, 21_i64}), ext
    end
  end

  it "reads PSD, DDS, HDR and PNM headers" do
    psd = Bytes.new(26)
    "8BPS".to_slice.copy_to(psd)
    psd[17] = 0x15_u8 # height 21, big-endian at 14
    psd[21] = 0x25_u8 # width 37, big-endian at 18
    Burl::UI::ImageHeader.dimensions(psd, ".psd").should eq({37_i64, 21_i64})

    dds = Bytes.new(128)
    "DDS ".to_slice.copy_to(dds)
    dds[12] = 21_u8
    dds[16] = 37_u8
    Burl::UI::ImageHeader.dimensions(dds, ".dds").should eq({37_i64, 21_i64})

    hdr = "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 21 +X 37\n".to_slice
    Burl::UI::ImageHeader.dimensions(hdr, ".hdr").should eq({37_i64, 21_i64})

    Burl::UI::ImageHeader.dimensions("P6\n# a comment\n37 21\n255\n".to_slice, ".ppm").should eq({37_i64, 21_i64})
  end

  it "answers nil, which is a refusal, for the formats it does not read" do
    {".ktx", ".pkm", ".pvr", ".astc", ".webp", ".svg"}.each do |ext|
      Burl::UI::ImageHeader.dimensions(Bytes.new(64, 1_u8), ext).should be_nil, ext
    end
    Burl::UI::ImageHeader.dimensions(Bytes[0x53, 0x80, 0xF6, 0x34] + Bytes.new(100), ".pic").should be_nil
  end
end

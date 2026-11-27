require "./spec_helper"
require "../src/burl_ui/picture_still"

# Pictures made in-process with raylib's own generators and encoder, so the
# examples need no fixture files: the encoder is the same one `prepare` uses.
# Through a file: raylib 6.0 writes only PNG to memory, and a picture here is
# also a BMP or a JPEG.
private def ps_encode(image : Raylib::Image, ext : String) : Bytes
  path = File.tempname("ps-spec", ext)
  begin
    raise "raylib could not write #{ext}" unless Raylib.export_image?(image, path)
    File.read(path).to_slice
  ensure
    File.delete?(path)
  end
end

private def ps_picture(w : Int32, h : Int32, ext : String, alpha : UInt8 = 255_u8) : Bytes
  image = Raylib.gen_image_gradient_linear(w, h, 20, Raylib::Color.new(r: 200, g: 60, b: 30, a: alpha), Raylib::Color.new(r: 20, g: 90, b: 220, a: alpha))
  bytes = ps_encode(image, ext)
  Raylib.unload_image(image)
  bytes
end

private def ps_dims(bytes : Bytes, ext : String) : {Int32, Int32, Int32}
  image = Raylib.load_image_from_memory(ext, bytes.to_unsafe, bytes.size)
  min_alpha = 255
  colors = Raylib.load_image_colors(image)
  (image.width * image.height).times { |i| min_alpha = {min_alpha, colors[i].a.to_i}.min }
  Raylib.unload_image_colors(colors)
  result = {image.width.to_i, image.height.to_i, min_alpha}
  Raylib.unload_image(image)
  result
end

describe Burl::UI::PictureStill do
  it "scales a large opaque photo to fit 512 and stores it as a JPEG much smaller than the PNG it came as" do
    source = ps_picture(1600, 1200, ".png")
    prepared = Burl::UI::PictureStill.prepare(source).not_nil!
    prepared.format.should eq(Burl::UI::PictureCaps::Format::Jpeg)
    {prepared.width, prepared.height}.should eq({512, 384})
    jw, jh, _ = ps_dims(prepared.bytes, ".jpg")
    {jw, jh}.should eq({512, 384})
    Burl::UI::PictureCaps.format(prepared.bytes).should eq(Burl::UI::PictureCaps::Format::Jpeg)
    prepared.bytes.size.should be < source.size
  end

  it "keeps a picture that already fits at its own size, and does not enlarge it" do
    prepared = Burl::UI::PictureStill.prepare(ps_picture(40, 30, ".png")).not_nil!
    {prepared.width, prepared.height}.should eq({40, 30})
    kw, kh, _ = ps_dims(prepared.bytes, ".jpg")
    {kw, kh}.should eq({40, 30})
  end

  it "stores a picture with transparency as a PNG, and keeps the transparency" do
    prepared = Burl::UI::PictureStill.prepare(ps_picture(600, 300, ".png", alpha: 128_u8)).not_nil!
    prepared.format.should eq(Burl::UI::PictureCaps::Format::Png)
    {prepared.width, prepared.height}.should eq({512, 256})
    w, h, min_alpha = ps_dims(prepared.bytes, ".png")
    {w, h}.should eq({512, 256})
    min_alpha.should be < 255
  end

  it "reads a BMP and a JPEG as well as a PNG" do
    # Read, at its own size; whether it is stored as PNG or JPEG is its
    # transparency's (a 32-bit BMP written from RGBA can carry an alpha).
    Burl::UI::PictureStill.prepare(ps_picture(64, 64, ".bmp")).not_nil!.width.should eq(64)
    Burl::UI::PictureStill.prepare(ps_picture(64, 64, ".jpg")).not_nil!.width.should eq(64)
  end

  it "answers nil for what is not a still it can decode" do
    Burl::UI::PictureStill.prepare("just some words".to_slice).should be_nil
    Burl::UI::PictureStill.prepare(Bytes.new(0)).should be_nil
    png = ps_picture(200, 200, ".png")
    Burl::UI::PictureStill.prepare(png[0, 40]).should be_nil                                                           # named by its first bytes, then cut short
    Burl::UI::PictureStill.prepare(Bytes[0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0, 0, 0, 0, 0x3B]).should be_nil # a GIF is not a still
  end
end

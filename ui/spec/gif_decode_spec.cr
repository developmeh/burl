require "./spec_helper"
require "raylib-cr"
require "../src/burl_ui/sticker_pictures"

# Plan 1857 S1d: raylib's GIF decode (the stb_image it vendors) against a
# reference, ImageMagick's composite of each frame, committed beside the GIF
# as `<name>-ref-<frame>.png` (ui/stickers-src/make.sh writes the bundled
# ones). A decode that is merely the same twice can still be wrong; this is
# what found that a one-line fix to stb v2.30 was.
#
# Pixels compare by alpha everywhere and by colour where opaque: a fully
# transparent pixel's colour bytes are not part of the picture.
GIF_DIR = "#{__DIR__}/gif"

private def gd_frames(bytes : Bytes) : {Array(Bytes), Int32, Int32}
  frames = 0
  image = Raylib.load_image_anim_from_memory(".gif", bytes.to_unsafe, bytes.size, pointerof(frames))
  raise "raylib could not decode the GIF" if image.data.null? || frames <= 0
  size = image.width * image.height * 4
  decoded = (0...frames).map do |i|
    frame = Bytes.new(size)
    (image.data.as(UInt8*) + i * size).copy_to(frame.to_unsafe, size)
    frame
  end
  w, h = image.width, image.height
  Raylib.unload_image(image)
  {decoded, w, h}
end

private def gd_reference(path : String) : Bytes
  bytes = File.read(path).to_slice
  image = Raylib.load_image_from_memory(".png", bytes.to_unsafe, bytes.size)
  raise "raylib could not decode #{path}" if image.data.null?
  Raylib.image_format(pointerof(image), Raylib::PixelFormat::UncompressedR8g8b8a8.to_i)
  size = image.width * image.height * 4
  pixels = Bytes.new(size)
  image.data.as(UInt8*).copy_to(pixels.to_unsafe, size)
  Raylib.unload_image(image)
  pixels
end

# How many pixels of `got` differ from `want`.
private def gd_differ(got : Bytes, want : Bytes) : Int32
  n = 0
  (got.size // 4).times do |p|
    o = p * 4
    if got[o + 3] != want[o + 3]
      n += 1
    elsif got[o + 3] != 0 && (got[o] != want[o] || got[o + 1] != want[o + 1] || got[o + 2] != want[o + 2])
      n += 1
    end
  end
  n
end

# Each frame's differing pixel count against its reference.
private def gd_compare(gif : Bytes, stem : String) : Array(Int32)
  frames, _, _ = gd_frames(gif)
  refs = Dir.glob("#{GIF_DIR}/#{stem}-ref-*.png").size
  raise "#{stem}: #{frames.size} frames decoded, #{refs} references" unless refs == frames.size
  frames.map_with_index { |frame, i| gd_differ(frame, gd_reference("#{GIF_DIR}/#{stem}-ref-#{i}.png")) }
end

describe "raylib's GIF decode, against ImageMagick's composite" do
  Burl::UI::StickerPictures::ALL.each do |sticker|
    it "decodes burl's #{sticker.label} sticker exactly, every frame" do
      gd_compare(sticker.bytes, File.basename(sticker.file, ".gif")).should eq([0] * 8)
    end
  end

  # A person's GIF with three frames in a row that "restore to previous"
  # (disposal 3), made by plain ImageMagick. Frame 2 is a circle alone on an
  # empty canvas (221 opaque pixels). stb v2.30 read it from before its own
  # buffer; v2.30 with that pointer moved inside the buffer drew the square
  # under it (1681).
  it "decodes consecutive restore-to-previous frames exactly" do
    gd_compare(File.read("#{GIF_DIR}/person-previous.gif").to_slice, "person-previous").should eq([0, 0, 0])
  end

  # The known residual of stb v2.34, asserted as it is so that a stb update
  # that fixes it is a visible change here. Frame 1 (a red square at 8,8,
  # disposal "restore to background") is followed by frame 2 (a green square
  # at 12,12 over it, disposal "restore to previous"). The spec, and
  # ImageMagick, restore frame 2's area to the canvas as it was before frame
  # 2 was drawn, with the red square already cleared. stb restores it from
  # the last frame that was not restore-to-previous as that frame was shown,
  # red square and all (`saved_pixels = frame + 1`, stb_image.h line 6786 at
  # nothings/stb 1da9ade1e), so 64 red pixels come back in frame 3.
  it "differs from ImageMagick by 64 pixels on frame 3 after background then previous (stb v2.34's known residual)" do
    gd_compare(File.read("#{GIF_DIR}/background-previous.gif").to_slice, "background-previous").should eq([0, 0, 0, 64])
  end
end

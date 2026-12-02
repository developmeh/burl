require "./spec_helper"
require "raylib-cr"

# Plan 1857 G2's two pixel ACs, held across goldens (REVIEW 2047):
#
# - "Every pixel outside a grounded pane is unchanged": each ground
#   scenario's golden is its base's, ground-none, at every pixel outside
#   the rectangles its rules name in `ground` lines, and differs from it
#   inside them (the presence control: a ground that painted nothing would
#   pass the first half).
# - "With shaders turned off, every pane is its plain fill, byte for byte
#   the golden without the binding": ground-untrusted is
#   ground-untrusted-none at every pixel.
#
# The render check compares each frame to its golden exactly (FUZZ=0 on a
# listed renderer), so what holds between the goldens holds for the
# frames. The rectangles come from the scenario's own rules, so the spec
# and the rules cannot name different panes.

private GG_RENDER = "#{__DIR__}/render"

private def gg_pixels(name : String) : {Bytes, Int32, Int32}
  path = "#{GG_RENDER}/golden/#{name}.png"
  bytes = File.read(path).to_slice
  image = Raylib.load_image_from_memory(".png", bytes.to_unsafe, bytes.size)
  raise "raylib could not decode #{path}" if image.data.null?
  Raylib.image_format(pointerof(image), Raylib::PixelFormat::UncompressedR8g8b8a8.to_i)
  size = image.width * image.height * 4
  pixels = Bytes.new(size)
  image.data.as(UInt8*).copy_to(pixels.to_unsafe, size)
  w, h = image.width, image.height
  Raylib.unload_image(image)
  {pixels, w, h}
end

# The `ground <region> <shader> <x> <y> <w> <h>` lines of a scenario's rules.
private def gg_grounds(name : String) : Array({Int32, Int32, Int32, Int32})
  File.read_lines("#{GG_RENDER}/expect/#{name}.rules").compact_map do |line|
    parts = line.split
    next unless parts[0]? == "ground" && parts.size == 7
    {parts[3].to_i, parts[4].to_i, parts[5].to_i, parts[6].to_i}
  end
end

# Pixels that differ between two goldens, counted outside and inside `rects`.
private def gg_split(a : String, b : String, rects) : {Int32, Int32}
  pa, w, h = gg_pixels(a)
  pb, wb, hb = gg_pixels(b)
  raise "#{a} is #{w}x#{h} and #{b} is #{wb}x#{hb}" unless {w, h} == {wb, hb}
  outside = inside = 0
  h.times do |y|
    w.times do |x|
      i = (y * w + x) * 4
      next if pa[i, 4] == pb[i, 4]
      if rects.any? { |(rx, ry, rw, rh)| x >= rx && x < rx + rw && y >= ry && y < ry + rh }
        inside += 1
      else
        outside += 1
      end
    end
  end
  {outside, inside}
end

private GG_GROUNDED = %w[
  ground-dusk-wash-tree ground-dusk-wash-body ground-dusk-wash-context
  ground-dusk-wash-footer ground-dusk-wash-help ground-cloud-meadow-tree
]

describe "Ground goldens (plan 1857 G2)" do
  GG_GROUNDED.each do |name|
    it "#{name} changes no pixel outside its ground, and some inside it" do
      rects = gg_grounds(name)
      rects.empty?.should be_false
      outside, inside = gg_split(name, "ground-none", rects)
      {name, outside}.should eq({name, 0})
      (inside > 0).should be_true
    end
  end

  it "draws every pane as its plain fill with shaders not enabled, byte for byte" do
    gg_grounds("ground-untrusted").should be_empty
    outside, inside = gg_split("ground-untrusted", "ground-untrusted-none", [] of {Int32, Int32, Int32, Int32})
    {outside, inside}.should eq({0, 0})
  end
end

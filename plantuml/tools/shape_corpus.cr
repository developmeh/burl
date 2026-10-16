# Writes `spec/fixtures/shape/`: the lines `shape-check.sh` shapes with
# `PDF::Shape.harfbuzz` and with `hb-shape`, which must agree (plan 318
# slice C, formal-spec 10 T7). Random runs of bases from one script, a
# few common characters, and up to three combining marks after each
# base, every mark Noto Sans maps among them (three in four from
# U+0300-036F). HAND-RUN; the lines are committed and fixed.
#
#     crystal run tools/shape_corpus.cr
require "../src/plantuml/pdf"

alias Shape = PlantUML::PDF::Shape

def corpus(script : String, face : PlantUML::PDF::TTF, n : Int32, seed : Int32) : String
  has = ->(c : Int32) { face.gid(c) != 0 && Shape.unreproduced(c).nil? }
  ranges = {
    "latn" => [0x41..0x5A, 0x61..0x7A, 0xC0..0x24F, 0x250..0x2AF, 0x1E00..0x1EFF, 0x2C60..0x2C7F, 0xA720..0xA7FF],
    "grek" => [0x370..0x3FF, 0x1F00..0x1FFF],
    "cyrl" => [0x400..0x52F, 0x1C80..0x1C8F, 0xA640..0xA69F],
    "zyyy" => [0x20..0x40, 0x2B0..0x2FF, 0x2000..0x206F],
  }
  bases = ranges[script].flat_map(&.to_a).select { |c| has.call(c) && !c.unsafe_chr.mark? }
  marks = [0x300..0x36F, 0x483..0x489, 0x1AB0..0x1AFF, 0x1DC0..0x1DFF, 0x20D0..0x20FF, 0xFE20..0xFE2F, 0x2DE0..0x2DFF, 0xA66F..0xA69F]
    .flat_map(&.to_a).select { |c| has.call(c) && c.unsafe_chr.mark? }
  common = marks.select { |m| m <= 0x36F }
  extras = [0x20, 0x2E, 0x31, 0x2D]
  r = Random.new(seed)
  esc = ->(c : Int32) { 0x20 < c < 0x7F && c != 0x5C ? c.chr.to_s : "\\u#{c.to_s(16).upcase.rjust(4, '0')}" }
  String.build do |io|
    n.times do
      (1 + r.rand(4)).times do
        io << esc.call(r.rand < 0.1 ? extras.sample(r) : bases.sample(r))
        (r.rand < 0.15 ? 0 : 1 + r.rand(3)).times { io << esc.call(r.rand < 0.75 ? common.sample(r) : marks.sample(r)) }
      end
      io << '\n'
    end
  end
end

dest = Path[__DIR__, "..", "spec", "fixtures", "shape"].normalize
Dir.mkdir_p(dest)
{ {"latn", "regular", 1}, {"grek", "regular", 2}, {"cyrl", "regular", 3}, {"zyyy", "regular", 4},
 {"latn", "italic", 5}, {"cyrl", "italic", 6} }.each do |(script, face, seed)|
  f = face == "italic" ? PlantUML::PDF::NOTO_SANS_ITALIC : PlantUML::PDF::NOTO_SANS
  File.write(dest / "#{script}-#{face}.txt", corpus(script, f, 1500, seed))
end

require "./render_arrow_ends_spec"

module EmptyItemsSpec
  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse(ArrowEndsSpec.body(body)))
  end

  # The diagram the T197 probes share, with `item` between its two messages.
  def self.around(item : String) : String
    "participant A\nparticipant B\nA -> B : x\n#{item}\nA -> B : y"
  end

  # The shard writes a character past ASCII as a numeric reference, the jar
  # raw (`&#8195;` and U+2003): the primitives with the references decoded.
  def self.prims(source : String) : Array(String)
    ArrowEndsSpec.prims(source).map(&.gsub(/&#(\d+);/) { $1.to_i.chr.to_s })
  end
end

# Plan 318, lane-puml-emptyitems: an empty divider or ref, drawn as 1.2026.8
# draws it (08 T197). A label is empty once the parser has trimmed it the
# Java way; U+2003, U+3000 and the like are glyphs, not emptiness, and a
# glyph the measure has none for is still refused under the glyph rule.
describe "an empty divider or ref, and Unicode whitespace in their labels (08 T197)" do
  it "reads T197's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T197").map(&.name).should eq(%w(t197a t197b t197c t197d t197e t197f t197g t197h t197i t197j t197k t197l t197m))
  end

  ArrowEndsSpec.transcripts("T197").each do |tr|
    it "draws every primitive of #{tr.name} (T197) as 1.2026.8 does, and nothing else" do
      want = tr.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = EmptyItemsSpec.prims(tr.source)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{tr.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
      left.should eq([] of String)
    end
  end

  # No transcript holds a font size: the empty divider's 28 counts no line
  # height (measured with `defaultFontSize 20`: the band 13 below the tile's
  # top, 114.48 against the message's 93.48 + 8), where a labelled one's does.
  it "keeps an empty divider 28 tall under defaultFontSize 20, and a labelled one grows (control)" do
    {"== ==" => 28.0, "== d ==" => 55.24}.each do |item, h|
      l = EmptyItemsSpec.layout("skinparam defaultFontSize 20\n" + EmptyItemsSpec.around(item))
      l.tile?(5).not_nil!.height(l.context).round(3).should eq(h)
    end
  end

  # No transcript can show it: padding's banner widens the canvas. An empty
  # divider stays 38 wide at `skinparam padding 5` (measured: its rules run
  # 10 to 48 under one participant), where a labelled one is 2N wider.
  it "keeps an empty divider's own width 38 under skinparam padding 5" do
    l = EmptyItemsSpec.layout("skinparam padding 5\nparticipant A\n== ==")
    l.tile?(3).not_nil!.extent(l.context).should eq({0.0, 38.0})
  end

  # burl-ff's `ws` set, each a single Unicode space: these four have a
  # glyph, so the divider draws its box and the ref its line. Crystal's
  # Unicode `strip` calls each of them empty; the test for empty must not.
  {'\u2003', '\u3000', '\u2007', '\u202F'}.each do |c|
    it "draws a box for a divider and a line for a ref of U+#{"%04X" % c.ord} alone" do
      EmptyItemsSpec.prims(ArrowEndsSpec.body(EmptyItemsSpec.around("== #{c} =="))).count(&.starts_with?("rect x=")).should eq(6)
      EmptyItemsSpec.prims(ArrowEndsSpec.body(EmptyItemsSpec.around("ref over A : #{c}"))).count(&.includes?(" #{c}")).should eq(1)
    end
  end

  # U+1680 is a ruled refusal: the measure has no glyph for it, and the
  # empty test must not route around that (coordinator, 2026-11-07).
  it "still refuses U+1680 under the glyph rule, in a divider and in a ref" do
    {"== \u1680 ==", "ref over A : \u1680", "ref over A\n\u1680\nend ref"}.each do |item|
      expect_raises(PlantUML::Render::Refused, "no glyph for U+1680") do
        EmptyItemsSpec.layout(EmptyItemsSpec.around(item))
      end
    end
  end
end

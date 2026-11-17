require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"
require "./oracle_expected"

# `skinparam ParticipantPadding` and `padding`, and the warnings banner
# (07 T22, T138; plan 318, lane-puml-pre; Paul, 2026-10-15: "Draw the
# banner"). Every fixture is the picture oracle's own SVG (`oracle/`),
# re-recorded from 1.2026.10 by plan 1354 M1. The warnings and the
# banner's geometry are re-recorded from 1.2026.10, plan 1354 M5a
# (2026-11-17): `padding` no longer warns, and ParticipantPadding warns
# in six lines that carry its value.
module BannerSpec
  def self.source(body : String) : String
    "@startuml\n#{body}\n@enduml\n"
  end

  def self.pages(body : String) : Array(String)
    PlantUML::Render::Svg.render_pages(PlantUML.parse(source(body)))
  end

  def self.fixture(name : String) : String
    OracleExpected.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end

  # A fixture without its `plantuml-src` instruction, which encodes the
  # source and so differs whenever the source does, and without the
  # `data-source-line` 1.2026.9 writes on its wrapper groups, which a
  # skinparam line above the diagram moves (1.2026.8 wrote none).
  def self.drawn(name : String) : String
    fixture(name).sub(/<\?plantuml-src [^?]*\?>/, "").gsub(/ data-source-line="\d+"/, "")
  end

  # nil when the shard's page draws as the fixture does, to three
  # decimals: the canvas, and every element's geometry and text. The
  # geometry goes first, since it names a missing element where the size
  # comparison, zipping the two lists, would fail on it unnamed.
  def self.difference(name : String, svg : String) : String?
    o = fixture(name)
    SvgGeometry.difference(o, svg) || SvgGeometry.size_difference(o, svg)
  end

  # The base `oracle/skinparam-noop-glyphs` was recorded from: every glyph
  # kind, a note of each shape, a self-message and a `newpage`.
  GLYPHS = "actor Ac\nboundary Bd\ncontrol Ct\ndatabase Db\nentity En\nqueue Qu\nparticipant P\nAc -> Bd : hi\nCt -> Db : x\n" \
           "En -> Qu : y\nnote left of Ac : a note\nhnote over Bd : an hnote\nrnote right of Qu : an rnote\nP -> P : self\n" \
           "newpage\nAc -> Bd : p2"
end

# The six spellings the oracle draws as if they were not written: each
# fixture is byte for byte the plain one, both pages, at 40. They
# normalise to `participantpadding` (no reader) or `sequencepadding`
# (none either), and none is the one-line bare key that warns.
describe "ParticipantPadding and padding spellings that change nothing" do
  forms = {
    "seqpp"        => "skinparam sequenceParticipantPadding 40",
    "seqblockpp"   => "skinparam sequence {\n  ParticipantPadding 40\n}",
    "bareblockpp"  => "skinparam {\n  ParticipantPadding 40\n}",
    "partblockpad" => "skinparam participant {\n  Padding 40\n}",
    "seqpad"       => "skinparam sequencePadding 40",
    "seqblockpad"  => "skinparam sequence {\n  Padding 40\n}",
  }
  plain = BannerSpec.pages(BannerSpec::GLYPHS)

  forms.each do |name, lines|
    it "draws #{lines.inspect} exactly as the diagram without it, as 1.2026.10 does (#{name})" do
      {"", "-p2"}.each do |p|
        BannerSpec.drawn("partpad-glyphs-#{name}#{p}").should eq(BannerSpec.drawn("skinparam-noop-glyphs#{p}"))
      end
      PlantUML.parse(BannerSpec.source("#{lines}\n#{BannerSpec::GLYPHS}")).warnings.should be_empty
      BannerSpec.pages("#{lines}\n#{BannerSpec::GLYPHS}").should eq(plain)
    end
  end

  # The control: the one-line bare key is not the plain picture on the
  # oracle (the fixture differs), and the shard draws it as the fixture.
  it "draws the bare one-line key with the banner, on both pages, as 1.2026.10 does" do
    OracleExpected.check("render/oracle/partpad-glyphs-pp.svg", "render/oracle/partpad-glyphs-pp-p2.svg") do
      BannerSpec.drawn("partpad-glyphs-pp").should_not eq(BannerSpec.drawn("skinparam-noop-glyphs"))
      pages = BannerSpec.pages("skinparam ParticipantPadding 40\n#{BannerSpec::GLYPHS}")
      pages.size.should eq(2)
      {"", "-p2"}.each_with_index { |p, i| BannerSpec.difference("partpad-glyphs-pp#{p}", pages[i]).should be_nil }
    end
  end

  # `padding` pads every text (`render_padding_spec.cr`); a
  # `sequence { Padding }` is the key `sequencepadding`, which nothing
  # reads, so beside `padding 0` it changes nothing.
  it "reads `sequence { Padding }` as another key than padding" do
    BannerSpec.pages("skinparam padding 0\nskinparam sequence {\n Padding 7\n}\nA -> B").should eq(BannerSpec.pages("skinparam padding 0\nA -> B"))
  end
end

# Re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17), each case run on
# the jar (probes pp-same, pp-diff, pad-pp, pad-only, pp-locked,
# pp-block): a warning is its list of lines, and two are one only when
# every line matches.
describe "the warnings a diagram's skinparams raise" do
  it "warns for one-line ParticipantPadding only, once per value, in the order first raised" do
    w = ->(body : String) { PlantUML.parse(BannerSpec.source(body)).warnings }
    pp = ->(v : String) { ["'skinparam ParticipantPadding' is ignored: use a style instead", "<style>", "participant {", "  Padding #{v}", "}", "</style>"] }
    w.call("skinparam ParticipantPadding 40\nA -> B").should eq([pp.call("40")])
    w.call("skinparam ParticipantPadding 4\nskinparam participantpadding 4\nA -> B").should eq([pp.call("4")])
    w.call("skinparam participantpadding 4\nskinparam PARTICIPANTPADDING 9\nA -> B").should eq([pp.call("4"), pp.call("9")])
    w.call("skinparamlocked ParticipantPadding 4\nA -> B").should eq([pp.call("4")])
    w.call("skinparam padding 0\nskinparam ParticipantPadding 1\nA -> B").should eq([pp.call("1")])
    w.call("skinparam padding 0\nA -> B").should be_empty
    w.call("skinparam ParticipantPadding   7  \nA -> B").should eq([pp.call("7")])
    w.call("skinparam sequenceParticipantPadding 4\nskinparam {\n ParticipantPadding 4\n padding 0\n}\nA -> B").should be_empty
    w.call("A -> B").should be_empty
  end
end

# The banner's own geometry (07 T138), each against 1.2026.10's SVG.
describe "the warnings banner" do
  {
    "banner-pp"      => "skinparam ParticipantPadding 40\nA -> B : hello",
    "banner-both"    => "skinparam ParticipantPadding 40\nskinparam padding 0\nA -> B : hello",
    "banner-bothrev" => "skinparam padding 0\nskinparam ParticipantPadding 40\nA -> B : hello",
    "banner-pad0"    => "skinparam padding 0\nA -> B : hello",
    "banner-legend"  => "skinparam ParticipantPadding 40\nA -> B : hello\nlegend\nsome legend\nendlegend",
    "banner-legtop"  => "skinparam ParticipantPadding 40\nA -> B : hello\nlegend top\nTL\nendlegend",
    "banner-wide"    => "skinparam ParticipantPadding 40\nparticipant A\nparticipant B\nparticipant C\nparticipant D\n" \
                     "participant E\nparticipant F\nA -> F : a rather long message label to make the diagram wide enough",
    "banner-box"                => "skinparam ParticipantPadding 40\nbox \"Bx\"\nparticipant A\nend box\nA -> B : hello",
    "banner-sc2"                => "scale 2\nskinparam ParticipantPadding 40\nA -> B : hello",
    "banner-monochrome-true"    => "skinparam monochrome true\nskinparam ParticipantPadding 40\nA -> B : hello",
    "banner-monochrome-reverse" => "skinparam monochrome reverse\nskinparam ParticipantPadding 40\nA -> B : hello",
    # Recorded from 1.2026.10, plan 1354 M5a (2026-11-17): two values warn
    # twice and one value once, and `padding` adds nothing to the banner.
    "banner-pp-two"  => "skinparam ParticipantPadding 4\nskinparam participantpadding 9\nA -> B : hello",
    "banner-pp-same" => "skinparam ParticipantPadding 4\nskinparam participantpadding 4\nA -> B : hello",
    "banner-pad-pp"  => "skinparam padding 5\nskinparam ParticipantPadding 4\nA -> B : hello",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      OracleExpected.check("render/oracle/#{name}.svg") do
        pages = BannerSpec.pages(body)
        pages.size.should eq(1)
        BannerSpec.difference(name, pages[0]).should be_nil
      end
    end
  end

  # Paint is not in `difference`: the rect's and the text's, read off
  # the shard's SVG against the fixture's (which writes `#FFC` for
  # `#FFFFCC`), plain and under each monochrome. The rect and first line
  # are 1.2026.10's, re-recorded by plan 1354 M5a.
  it "paints the rect and the text as 1.2026.10 does" do
    OracleExpected.check("render/oracle/banner-pp.svg", "render/oracle/banner-monochrome-true.svg", "render/oracle/banner-monochrome-reverse.svg") do
      {
        ""                               => {"banner-pp", {"#FFC", "#FD8", "#000"}, {"#FFFFCC", "#FFDD88", "#000000"}},
        "skinparam monochrome true\n"    => {"banner-monochrome-true", {"#F9F9F9", "#DDD", "#000"}, {"#F9F9F9", "#DDDDDD", "#000000"}},
        "skinparam monochrome reverse\n" => {"banner-monochrome-reverse", {"#060606", "#222", "#FFF"}, {"#060606", "#222222", "#FFFFFF"}},
      }.each do |body, (name, (o_fill, o_stroke, o_ink), (fill, stroke, ink))|
        o = BannerSpec.fixture(name)
        o.should contain(%(<rect x="8" y="8" width="383.271" height="74.844" fill="#{o_fill}" style="stroke:#{o_stroke};stroke-width:3;" rx="2.5" ry="2.5"/>))
        o.should contain(%(<text x="15" y="18.641" fill="#{o_ink}" font-size="10" textLength="373.271" font-family="monospace">))
        svg = BannerSpec.pages("#{body}skinparam ParticipantPadding 40\nA -> B : hello")[0]
        svg.should contain(%(<rect fill="#{fill}" height="74.8438" rx="2.5" ry="2.5" style="stroke:#{stroke};stroke-width:3;" width="383.2715" x="8" y="8"/>))
        svg.should contain(%(<text fill="#{ink}" font-family="monospace" font-size="10" lengthAdjust="spacing" textLength="373.2715" x="15" y="18.6406">))
      end
    end
  end

  # The oracle's SVG writer writes a monospace text's spaces as NBSP
  # (`SvgGraphics.java:729-730`); a label's stay spaces.
  it "writes the banner's spaces as NBSP and a label's as spaces" do
    svg = BannerSpec.pages("skinparam ParticipantPadding 40\nA -> B : hello world")[0]
    svg.should contain(">'skinparam&#160;ParticipantPadding'&#160;is&#160;ignored:")
    svg.should contain(">hello world<")
  end
end

require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Two or more notes beside one self-message (plan 1354 G2; upstream
# be41235d, #2939). 1.2026.8 and 1.2026.9 failed on them with a
# ClassCastException; 1.2026.10 draws them, each note wrapping the tile
# before it: every note at the row's top, a right note outward of the
# earlier right notes and a left one outward of the earlier left notes.
# Every fixture is the picture oracle's own SVG, recorded 2026-11-17 from
# the 1.2026.10 jar (`a00eddaf`), one per run of sides the corpus has
# (burl-pumlgain's census: RL 13, LL 12, LR 9, RR 7, RLL 1, LLL 1).
module SelfNotesSpec
  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end
end

describe "several notes beside one self-message" do
  {
    "selfnotes-rl"   => "A -> A : self\nnote right : r\nnote left : l",
    "selfnotes-lr"   => "A -> A : self\nnote left : l\nnote right : r",
    "selfnotes-rr"   => "A -> A : self\nnote right : r1\nnote right : a wider r2",
    "selfnotes-ll"   => "A -> A : self\nnote left : l1\nnote left : a wider l2",
    "selfnotes-rll"  => "participant Z\nA -> A : self\nnote right : r\nnote left : l1\nnote left : l2",
    "selfnotes-lll"  => "B -> B : self\nnote left : l1\nnote left : l2\nnote left : l3",
    "selfnotes-tall" => "A -> A : self\nnote right : one\\ntwo\\nthree\nnote left : l",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      d.unsupported.map(&.construct).should be_empty
      pages = PlantUML::Render::Svg.render_pages(d)
      pages.size.should eq(1)
      o = SelfNotesSpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
      # The paints too, the self-message's arrowhead's miter join among
      # them: a note is a path, and only a closed polygon carries one.
      SvgGeometry.paint_difference(o, pages[0], by_value: true).should be_nil
    end
  end
end

# A note beside a self-message after a note above or below it (plan 1354
# G3; upstream be41235d). 1.2026.8 and 1.2026.9 failed on it with a
# ClassCastException: the wrapper is `CommunicationTileNoteTop` (or
# `Bottom`), not a self tile. 1.2026.10 wraps each note around the tile
# before it, in source order. A right note starts at the wrapper's
# `getMaxX`, which a note above or below widens to its own right edge
# (tr-wide); a left note ends at `getMinX`; both sit at the row's top. Every
# fixture is the picture oracle's own SVG, recorded 2026-11-18 from the
# 1.2026.10 jar (`a00eddaf`). The corpus has the runs TL 7, BL 3, TR 2
# and BR 2 (burl-pumlgain's census).
describe "a note beside a self-message after a note above or below it" do
  {
    "selfstack-tl"       => "participant Z\nA -> A : self\nnote top : t\nnote left : l",
    "selfstack-tr"       => "A -> A : self\nnote top : t\nnote right : r",
    "selfstack-bl"       => "participant Z\nA -> A : self\nnote bottom : b\nnote left : l",
    "selfstack-br"       => "A -> A : self\nnote bottom : b\nnote right : r",
    "selfstack-tr-wide"  => "A -> A : self\nnote top : a much wider top note text\nnote right : r",
    "selfstack-bl-wide"  => "participant Z\nA -> A : self\nnote bottom : a much wider bottom note text\nnote left : two\\nlines",
    "selfstack-tl-rev"   => "participant A\nparticipant B\nB <- B : selfleft\nnote top : t\nnote left : nl",
    "selfstack-rtr"      => "A -> A : self\nnote right : r1\nnote top : t\nnote right : r2",
    "selfstack-br-block" => "participant Z\nA -> A : self\nnote bottom : b\nnote right\nblock\nbody\nend note\nZ -> A : after",
    # An earlier note on the same side stays drawn and in the canvas:
    # 1.2026.10 wraps it, where an edge message's later note supersedes it.
    "selfstack-rtr-wide" => "A -> A : self\nnote right : a much wider r1\nnote top : t\nnote right : r2",
    "selfstack-ltl-wide" => "participant Z\nA -> A : self\nnote left : a much wider l1\nnote top : t\nnote left : l2",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml\n")
      d.unsupported.map(&.construct).should be_empty
      pages = PlantUML::Render::Svg.render_pages(d)
      pages.size.should eq(1)
      o = SelfNotesSpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
      SvgGeometry.paint_difference(o, pages[0], by_value: true).should be_nil
    end
  end
end

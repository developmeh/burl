require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A box title's lines under `skinparam defaultTextAlignment center` (07 T140,
# plan 318 BOXTITLECENTRE). 1.2026.8 centres each line within the widest, as
# it centres a note's (`box` inherits the root style's `HorizontalAlignment`,
# which `defaultTextAlignment` sets); under `left`, or with no key, every line
# starts at the block's left. Each fixture is the picture oracle's own SVG
# (`oracle/`, recorded 2026-11-06, the jar at `149874a`). The three `c4-`
# fixtures carry the box titles of the C4 expansions c4-bank, c4-b-boundary
# and c4-g-container-boundary, the only difference those three show against
# 1.2026.8 once their refused lines are blanked (RND-3b, note 1191). The last
# has the narrower line first.
module BoxTitleSpec
  def self.shard(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end
end

describe "a box title's lines under defaultTextAlignment" do
  %w(
    box-title-centre
    box-title-centre-three
    box-title-centre-c4-bank
    box-title-centre-c4-b-boundary
    box-title-centre-c4-g-container-boundary
    box-title-left
  ).each do |file|
    it "draws #{file} as the oracle does" do
      dir = Path[__DIR__, "fixtures", "render", "oracle"]
      recorded = File.read(dir / "#{file}.svg")
      svg = BoxTitleSpec.shard(File.read(dir / "#{file}.puml"))
      (SvgGeometry.difference(recorded, svg) || SvgGeometry.size_difference(recorded, svg)).should be_nil
    end
  end

  # `right` is honoured by 1.2026.8 too (each line ends at the widest's
  # right), and stays refused by name: it reaches no source, and it is a
  # separate path to prove (burl-coordinator, 2026-11-06).
  it "still refuses defaultTextAlignment right by name" do
    expect_raises(PlantUML::Render::Refused, "skinparam defaultTextAlignment right") do
      BoxTitleSpec.shard("@startuml\nskinparam defaultTextAlignment right\nbox \"a\\nbc\"\nparticipant A\nend box\nA -> B : m\n@enduml\n")
    end
  end
end

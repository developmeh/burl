require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# `skinparam MinClassWidth N` centres a participant's or collections' text
# in the N its box is widened to, in the head and the footbox, unless
# `defaultTextAlignment left` keeps it at the left padding (plan 1354, M3;
# upstream 54cbdd6e). An actor is not widened, and a name wider than N is
# not moved. Each fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/mcw-*.svg` beside its `.puml`), recorded
# 2026-11-17 from PlantUML 1.2026.10 (a00eddaf).
module MinClassWidthSpec
  def self.dir : Path
    Path[__DIR__, "fixtures", "render", "oracle"]
  end

  def self.shard(name : String) : String
    source = File.read(dir / "mcw-#{name}.puml")
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.recorded(name : String) : String
    File.read(dir / "mcw-#{name}.svg")
  end
end

describe "skinparam MinClassWidth and a participant's text" do
  %w(participant-100 collections-100 stereotype-120 lines-120 wider-name-60 actor-100
    align-left-100 align-center-100 font-size-100 no-footbox-100).each do |name|
    it "draws mcw-#{name} as the oracle does" do
      recorded, svg = MinClassWidthSpec.recorded(name), MinClassWidthSpec.shard(name)
      SvgGeometry.difference(recorded, svg).should be_nil
      SvgGeometry.size_difference(recorded, svg).should be_nil
    end
  end

  # The raster corpus paints `fixtures/render/min-class-width-*.svg`, the
  # shard's own bytes for the same source as `mcw-participant-100` and
  # `mcw-collections-100`. Those bytes are checked here against the
  # oracle's geometry, since 1.2026.10 no longer draws them byte for byte.
  {"participant", "collections"}.each do |kind|
    it "keeps the raster corpus's min-class-width-#{kind}.svg the oracle's geometry" do
      painted = File.read(Path[__DIR__, "fixtures", "render", "min-class-width-#{kind}.svg"])
      File.read(Path[__DIR__, "fixtures", "raster", "min-class-width-#{kind}.puml"]).should eq(File.read(MinClassWidthSpec.dir / "mcw-#{kind}-100.puml"))
      SvgGeometry.difference(MinClassWidthSpec.recorded("#{kind}-100"), painted).should be_nil
    end
  end
end

require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"

# The raster checks' corpus (`spec/fixtures/raster/`, plan 318 slice 10):
# the sources the PNG and PDF checks lay out and paint as the CLI ships
# them. Each one named for a render fixture draws exactly that fixture's
# bytes, so the raster checks judge the pictures the byte specs pin; the
# fixtures that are the oracle's own SVG are listed in `oracle-svgs.txt`.
module RasterSourcesSpec
  RASTER = Path[__DIR__, "fixtures", "raster"]
  RENDER = Path[__DIR__, "fixtures", "render"]

  def self.sources : Hash(String, String)
    Dir.glob((RASTER / "*.puml").to_s).sort.to_h { |f| {File.basename(f, ".puml"), File.read(f)} }
  end

  def self.oracle_svgs : Array(String)
    File.read(RASTER / "oracle-svgs.txt").lines.reject(&.starts_with?("#")).map(&.strip).reject(&.empty?)
  end

  def self.fixtures : Array(String)
    Dir.glob((RENDER / "*.svg").to_s).sort.map { |f| File.basename(f) }
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end
end

describe "the raster corpus" do
  it "covers every render fixture: a source of its name, or listed as the oracle's own SVG" do
    names = RasterSourcesSpec.sources.keys
    RasterSourcesSpec.fixtures.size.should be > 80
    RasterSourcesSpec.fixtures.reject { |f| names.includes?(f.rchop(".svg")) || RasterSourcesSpec.oracle_svgs.includes?(f) }.should eq([] of String)
    RasterSourcesSpec.oracle_svgs.each { |f| RasterSourcesSpec.fixtures.should contain(f) }
  end

  it "draws each shard fixture's bytes from the source of its name" do
    compared = 0
    RasterSourcesSpec.sources.each do |name, source|
      file = "#{name}.svg"
      next unless RasterSourcesSpec.fixtures.includes?(file) && !RasterSourcesSpec.oracle_svgs.includes?(file)
      RenderProvenanceSpec.beside(file, RasterSourcesSpec.svg(source)).should eq(File.read(RasterSourcesSpec::RENDER / file)), "#{name}.puml does not draw #{file}"
      compared += 1
    end
    compared.should eq(107)
  end

  it "draws every source, refusing none" do
    RasterSourcesSpec.sources.each do |name, source|
      RasterSourcesSpec.svg(source).should start_with("<svg "), name
    end
  end
end

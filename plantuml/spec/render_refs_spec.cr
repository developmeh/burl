require "./spec_helper"
require "./render_provenance_spec"
require "../src/plantuml/render"
require "./gherkin/oracle_geometry"

# Plan 318 slice 4: `ref over` (08 T59). Three diagrams are 1.2026.3's SVG
# byte for byte (recorded 2026-10-05, `<?plantuml ...?>` cut); the rest
# are checked against numbers read off 1.2026.8's SVG the same day, to
# its three decimals. The two versions draw refs alike.
module RenderRefsSpec
  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body}\n@enduml\n"))
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", name])
  end

  def self.ref(l : PlantUML::Render::Layout) : PlantUML::Render::RefDraw
    l.all_tiles.compact_map(&.as?(PlantUML::Render::RefTile)).first.drawn(l)
  end

  def self.lines(l : PlantUML::Render::Layout) : Array({String, Float64, Float64})
    ref(l).texts.map { |t| {t.text, t.x.round(3), t.y.round(3)} }
  end
end

describe "slice 4's refs, against the oracle's SVG" do
  # T59: over two columns, whose spacing the frame widens.
  it "draws T59's ref byte for byte as 1.2026.3 did (refs-t59.svg)" do
    l = RenderRefsSpec.layout("ref over A, B : see other\nA -> B : x")
    RenderProvenanceSpec.beside("refs-t59.svg", PlantUML::Render::Svg.render(l)).should eq(RenderRefsSpec.fixture("refs-t59.svg"))
  end

  # Over one column after a message: the frame overhangs B's lifeline
  # and grows the canvas instead of pushing anything.
  it "draws a ref over one column byte for byte as 1.2026.3 did (refs-over-one.svg)" do
    l = RenderRefsSpec.layout("A -> B : x\nref over B : y")
    RenderProvenanceSpec.beside("refs-over-one.svg", PlantUML::Render::Svg.render(l)).should eq(RenderRefsSpec.fixture("refs-over-one.svg"))
  end

  it "pushes the last column for a long text, the text 4 inside the frame" do
    l = RenderRefsSpec.layout("ref over A, B : a much longer reference text here\nA -> B : x")
    l.columns.map(&.x.round(3)).should eq([21.473, 203.447])
    RenderRefsSpec.lines(l).should eq([{"a much longer reference text here", 16.0, 87.896}])
  end

  it "breaks a `\\n` in the one-line form, each line centred" do
    l = RenderRefsSpec.layout("ref over A, B : two\\nlines\nA -> B : x")
    RenderRefsSpec.lines(l).should eq([{"two", 33.184, 87.896}, {"lines", 30.634, 104.24}])
    l.columns.first.bottom.round(3).should eq(159.168)
  end

  it "lays the block form out a line apiece, the widest setting the frame" do
    l = RenderRefsSpec.layout("ref over A, B\nline one\nline two longer\nend ref\nA -> B : x")
    RenderRefsSpec.lines(l).should eq([{"line one", 35.788, 87.896}, {"line two longer", 16.0, 104.24}])
    l.columns.map(&.x.round(3)).should eq([21.473, 94.967])
    f = RenderRefsSpec.ref(l).frame
    {f.x, f.w.round(3), f.h.round(3)}.should eq({12.0, 92.517, 60.394})
  end

  # A ref draws the same `fill="none"` 1.5 rect as a group's frame,
  # before its tab rather than after; the frame reader skips it, so
  # `the frame of the group` still reads the group's.
  it "draws a ref and a group byte for byte as 1.2026.3 did, and reads the group's frame off it (refs-and-group.svg)" do
    l = RenderRefsSpec.layout("ref over A, B : r\nalt ok\nA -> B : y\nend")
    svg = RenderRefsSpec.fixture("refs-and-group.svg")
    RenderProvenanceSpec.beside("refs-and-group.svg", PlantUML::Render::Svg.render(l)).should eq(svg)
    d = PlantUML.parse("@startuml\n!pragma teoz true\nparticipant A\nparticipant B\nref over A, B : r\nalt ok\nA -> B : y\nend\n@enduml\n")
    f = OracleGeometry.new(OracleSvg.parse(svg), d).frame(5)
    {f.x!.lo, f.y!.lo}.should eq({13.0, 105.118})
  end

  # burl-ff's pass on u59 (2026-10-11): a block ref's line follows a
  # note's rule, sized as written and drawn trimmed from where it would
  # have started, a blank line as one `&#160;`. Recorded 2026-10-11 off
  # 1.2026.3; 1.2026.8 draws the same geometry (a blank line as a space).
  {
    "refs-block-trailing-spaces" => "A -> B : m\nref over A, B\nab     \nend ref",
    "refs-block-leading-space"   => "A -> B : m\nref over A, B\nab\n  cd\nend ref",
    "refs-block-blank-line"      => "A -> B : m\nref over A, B\nab\n\ncd\nend ref",
  }.each do |name, body|
    it "draws #{name} byte for byte as 1.2026.3 did (#{name}.svg)" do
      RenderProvenanceSpec.beside("#{name}.svg", PlantUML::Render::Svg.render(RenderRefsSpec.layout(body))).should eq(RenderRefsSpec.fixture("#{name}.svg"))
    end
  end

  {
    "ref#pink over A : x"         => "a ref's colour",
    "ref over A [[http://x]] : x" => "a ref's link",
    "ref over A : **x**"          => "creole or an escape in a ref",
  }.each do |body, construct|
    it "refuses what slice 4 does not draw of a ref: #{construct}" do
      expect_raises(PlantUML::Render::Refused, construct) { RenderRefsSpec.layout(body) }
    end
  end
end

require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A legend written as a one-column creole table, as C4's `LAYOUT_WITH_LEGEND`
# writes it (formal-spec 11 S18, T18; plan 318, RND-3b E1,
# lane-puml-c4legend). Each fixture is a probe's source
# (`oracle/legend-*.puml`) and the picture oracle's own SVG of it (`.svg`),
# recorded 2026-11-08 from the jar at `149874a` with the oracle's fonts.conf:
# each blank, fill and run form in a cell, under C4's three legend keys and
# under none; the legend's colour keys one at a time; text alignment; and
# `c4src-f-layout`, the C4 source, drawn end to end.
module LegendTableSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "legend-*.puml").to_s).map { |f| File.basename(f, ".puml").lchop("legend-") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  # Each text's weight, fill, size and text, sorted (`difference` compares
  # neither of the first two, and pairs the elements as a multiset).
  def self.faces(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map do |n|
      next unless n.name == "text"
      "#{n["font-weight"]? || "-"}/#{PlantUML::Render::Colour.parse?(n["fill"]? || "") || "-"}/#{n["font-size"]?}/#{n.text}"
    end.sort
  end

  def self.legend(body : String) : String
    "@startuml\nparticipant A\nparticipant B\nA -> B : x\nlegend right\n#{body}\nendlegend\n@enduml\n"
  end

  # The legend's group as the shard writes it, and the same source under
  # `defaultTextAlignment center`. Only the group, since the key moves the
  # message's label too, and without its source line, which the key's own
  # line moves down one.
  def self.legend_group(source : String) : {String, String}
    centred = source.sub("@startuml\n", "@startuml\nskinparam defaultTextAlignment center\n")
    group = ->(s : String) { svg(s)[/<g class="legend".*?<\/g>/m].sub(/ data-source-line="\d+"/, "") }
    {group.call(source), group.call(centred)}
  end
end

describe "a legend table" do
  it "has the fixtures it was measured on" do
    LegendTableSpec.names.size.should eq(61)
  end

  LegendTableSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(LegendTableSpec::DIR / "legend-#{name}.svg")
      s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-#{name}.puml"))
      (SvgGeometry.difference(o, s) || SvgGeometry.size_difference(o, s)).should be_nil
      LegendTableSpec.faces(s).should eq(LegendTableSpec.faces(o))
    end
  end

  # The grid is in the legend's font colour, never its border's: under a
  # red font and a blue border, every grid line is red and the rect's
  # border blue (`g1`).
  it "draws the grid in the legend's font colour" do
    s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-g1-font-red-border-blue.puml"))
    lines = SvgGeometry.elements(s).select { |n| n.name == "line" && n["style"]?.to_s.includes?("stroke:#FF0000") }
    lines.size.should eq(5)
    SvgGeometry.elements(s).find! { |n| n.name == "rect" && n["rx"]? == "7.5" }["style"]?.to_s.should contain("stroke:#0000FF")
  end

  # A `<color:…>` run is drawn in its colour, and the blank after it, a
  # run of its own, in the legend's (`c4-r-col`, C4's header row's shape).
  it "draws a colour run in its colour" do
    s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-c4-r-col.puml"))
    LegendTableSpec.faces(s).should contain("-/#FF0000/14/a")
  end

  # Where both the fill and the border are `none`, no rect is written, a
  # text legend's as well as a table's (`c2-text-c4`; master wrote one).
  it "writes no rect for a legend with no fill and no border" do
    s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-c2-text-c4.puml"))
    SvgGeometry.elements(s).count { |n| n.name == "rect" && n["rx"]? == "7.5" }.should eq(0)
  end

  # `defaultTextAlignment center`, which C4 sets, moves no cell: the table
  # is drawn as without the key (`k1`-`k3`), where a legend's lines of
  # text are centred (`k5`), which is what makes the first half able to
  # fail.
  it "draws a table under defaultTextAlignment center as without it" do
    plain, centred = LegendTableSpec.legend_group(LegendTableSpec.legend("|<color:#000000>**Legend**</color> |\n|<#08427B> person |\n| a |"))
    centred.should eq(plain)
    plain, centred = LegendTableSpec.legend_group(LegendTableSpec.legend("wide text line\nab"))
    centred.should_not eq(plain)
  end

  # Not drawn, each by name: what C4's `LAYOUT_WITH_LEGEND` does not write,
  # and its `SHOW_LEGEND` table (E2).
  {
    {"|<#red> a | b |", "a legend table with more than one column"},
    {"|= h |\n|<#red> a |", "a header cell in a legend table"},
    {"text\n|<#red> a |", "text beside a table in a legend"},
    {"|<#red> a |\n<#red,#blue>| b |", "a table-wide colour after a legend table's first row"},
    {"<#red,#blue,#green>| a |", "a table-wide colour in a legend table"},
    {"<#red,#blue>|<#green> a |", "a row colour beside a table-wide colour in a legend table"},
    {"|<#red>|", "an empty cell in a legend table"},
    {"|<#red> <size:20>a</size> |", "a <size> larger than its legend table cell"},
    {"|<color:red>a |", "creole or an escape in a legend"},
    {"|<color:red>a <color:blue>b</color></color> |", "creole or an escape in a legend"},
  }.each do |(body, construct)|
    it "refuses #{body.gsub("\n", " / ")} as #{construct}" do
      e = expect_raises(PlantUML::Render::Refused) { LegendTableSpec.svg(LegendTableSpec.legend(body)) }
      e.construct.should eq(construct)
    end
  end

  {
    {"skinparam padding 4", "skinparam padding with a legend table"},
    {"skinparam legendBorderThickness 2", "skinparam legendBorderThickness with a legend table"},
    {"skinparam monochrome true", "skinparam monochrome with a legend table"},
  }.each do |(key, construct)|
    it "refuses a legend table under #{key}" do
      e = expect_raises(PlantUML::Render::Refused) { LegendTableSpec.svg(LegendTableSpec.legend("|<#red> a |").sub("@startuml\n", "@startuml\n#{key}\n")) }
      e.construct.should eq(construct)
    end
  end

  # A `<color:…>` run is read only in a legend table's cell: in a label it
  # is still refused.
  # The first row's `<#a,#b>`: `a` fills that row and `b` draws the whole
  # grid, the font colour's place (`w1`); `<#transparent,#transparent>`,
  # as C4's `SHOW_LEGEND` writes it, writes each grid line `stroke:none;`
  # with no width (`w3`).
  it "draws the grid in the first row's table-wide colour" do
    s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-w1-wide-red-blue.puml"))
    SvgGeometry.elements(s).count { |n| n.name == "line" && n["style"]?.to_s.includes?("stroke:#0000FF") }.should eq(5)
    s = LegendTableSpec.svg(File.read(LegendTableSpec::DIR / "legend-w3-wide-c4.puml"))
    SvgGeometry.elements(s).count { |n| n.name == "line" && n["style"]? == "stroke:none;" }.should eq(5)
  end

  it "refuses a colour run in a label" do
    e = expect_raises(PlantUML::Render::Refused) { LegendTableSpec.svg("@startuml\nA -> B : <color:red>a</color>\n@enduml\n") }
    e.construct.should eq("creole or an escape in a label")
  end
end

require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"

# Plain component diagrams, plan 2290 P1a (formal-spec 12 G6, S32, S33):
# `component` and `[x]` elements and the links between them. Each fixture
# in `fixtures/description/comp1a-*` is a source (three from
# plantuml.com's component and deployment pages, and probes k01-k14), the
# `.dot` text 1.2026.10 wrote on dot's stdin for it (through the logging
# shim on `GRAPHVIZ_DOT`), and the jar's SVG, recorded 2026-12-06 from
# 1.2026.10 (a00edda) with Graphviz 15.1.0.
module Comp1aSpec
  DIR = Path[__DIR__, "fixtures", "description"]

  def self.names : Array(String)
    Dir.glob((DIR / "comp1a-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end

  def self.graph(name : String) : PlantUML::Description::Graph
    PlantUML::Description.parse(File.read(DIR / "#{name}.puml"))
  end

  def self.svg(g : PlantUML::Description::Graph) : String
    PlantUML::Render::Svg.serialise(PlantUML::Description::Draw.page(g))
  end

  def self.dot_text(g : PlantUML::Description::Graph) : String
    pl = PlantUML::Description::Draw.plan(g)
    PlantUML::Description::Dot.text(pl.nodes, pl.edges, pl.clusters, g.left_to_right?)
  end

  # Each primitive's paint, the dash among it (as description_spec's).
  def self.paints(svg : String) : Array(String)
    hex = ->(v : String?) { v ? short_hex(v.downcase.delete(' ')) : "-" }
    SvgGeometry.elements(svg).map do |n|
      style = n["style"]? || ""
      fill = style[/fill:([^;]+)/, 1]? || n["fill"]?
      stroke = style[/stroke:([^;]+)/, 1]? || n["stroke"]?
      width = style[/stroke-width:([^;]+)/, 1]?
      dash = style[/stroke-dasharray:([^;]+)/, 1]? || n["stroke-dasharray"]?
      "#{n.name} f=#{hex.call(fill)} s=#{hex.call(stroke)} sw=#{width} da=#{dash}"
    end
  end

  def self.short_hex(v : String) : String
    v.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + v[1..].chars.map { |c| "#{c}#{c}" }.join : v
  end

  # The CLI's answer for a source: nil when it draws, else its refusal.
  def self.refusal(body : String) : String?
    page = IO::Memory.new
    err = IO::Memory.new
    rc = PlantUML::CLI.pipe("@startuml\n#{body}\n@enduml\n", "svg", page, err)
    rc == 0 ? nil : err.to_s
  end
end

describe "plain component diagrams (12 G6, S32, S33)" do
  it "has the fixtures it was measured on" do
    Comp1aSpec.names.size.should eq(17)
  end

  Comp1aSpec.names.each do |name|
    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
    end
  end

  it "hands a component source to the description path, and leaves a sequence one alone" do
    Comp1aSpec.refusal("component A\ncomponent B\nA --> B").should be_nil
    Comp1aSpec.refusal("[A] --> [B]").should be_nil
    PlantUML::CLI.parsed("@startuml\nAlice -> Bob : hi\n@enduml\n").should be_a(PlantUML::Diagram)
    PlantUML::CLI.parsed("@startuml\n[-> A : in\n@enduml\n").should be_a(PlantUML::Diagram)
    PlantUML::CLI.parsed("@startuml\n[*] --> A\nA --> [*]\n@enduml\n").should_not be_a(PlantUML::Description::Graph)
  end

  {
    {"component A <<svc>>\ncomponent B\nA --> B", "a component with a stereotype, a colour or a body"},
    {"component [Web Server] #Yellow\ncomponent B\nA --> B", "a component with a stereotype, a colour or a body"},
    {"component A\ncomponent B\nA -[#red]-> B", "a link written -[#red]->"},
    {"component A\ncomponent B\nA --o B", "a link written --o"},
    {"component A\nnode N\nA --> N", "node in a description diagram"},
    {"component A", "a description diagram of one element"},
    {"component A\ncomponent B\nskinparam componentStyle rectangle", "skinparam componentStyle in a component diagram"},
  }.each do |(body, name)|
    it "refuses #{name} by name" do
      Comp1aSpec.refusal(body).to_s.should contain(name)
    end
  end
end

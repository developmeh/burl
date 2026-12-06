require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Formal spec 01 S27, plan 318's SEQEXIT unit: `!exit` stops a diagram's
# reading at its line. Each fixture is a source (`oracle/seqexit-<name>`,
# a probe or a corpus source) and the picture oracle's own SVG of it,
# recorded 2026-12-06 from 1.2026.10 (a00edda, `picture-oracle.pin`).
module SeqExitSpec
  DIR = Path[__DIR__, "fixtures", "render", "oracle"]

  def self.names : Array(String)
    Dir.glob((DIR / "seqexit-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.texts(svg : String) : Array(String)
    SvgGeometry.elements(svg).compact_map { |n| n.text if n.name == "text" }
  end

  def self.messages(body : String) : Array(String)
    PlantUML.parse("@startuml\n#{body}\n@enduml\n").messages.map { |m| m.label || "" }
  end

  def self.refusal(body : String) : String?
    PlantUML.parse("@startuml\n#{body}\n@enduml\n").unsupported.first?.try(&.message)
  end
end

describe "S27: !exit stops the reading" do
  it "has the fixtures it was measured on" do
    SeqExitSpec.names.size.should eq(8)
  end

  SeqExitSpec.names.each do |name|
    it "draws #{name} as the oracle does" do
      o = File.read(SeqExitSpec::DIR / "#{name}.svg")
      s = SeqExitSpec.svg(File.read(SeqExitSpec::DIR / "#{name}.puml"))
      SvgGeometry.difference(o, s).should be_nil
      SvgGeometry.size_difference(o, s).should be_nil
      SeqExitSpec.texts(s).should eq(SeqExitSpec.texts(o))
    end
  end

  it "reads nothing after it, not even a line that is no syntax" do
    SeqExitSpec.messages("A -> B : one\n!exit\nC -> D : two\nthis is not syntax").should eq(["one"])
  end

  it "trims Java's whitespace around it, but not a no-break space" do
    SeqExitSpec.messages("A -> B : one\n \t!exit\t \nC -> D : two").should eq(["one"])
    SeqExitSpec.refusal("A -> B : one\n!exit \nC -> D : two").should_not be_nil
  end

  it "resumes at @unpause, which is not read, and reads an @append line's rest" do
    SeqExitSpec.messages("A -> B : one\n!exit\nC -> D : two\n@unpause\nE -> F : three").should eq(["one", "three"])
    SeqExitSpec.messages("A -> B : one\n!exit\n@append E -> F : three\nC -> D : two").should eq(["one", "three"])
  end

  it "leaves the next diagram unpaused" do
    d = PlantUML.parse("@startuml\nA -> B : one\n!exit\nE -> F : gone\n@enduml\n@startuml\nC -> D : two\n@enduml\n")
    d.messages.map(&.label).should_not contain("gone")
  end

  {
    {"A -> B : one\n!EXIT\nC -> D : two", "not in burl's preprocessor subset: !EXIT"},
    {"A -> B : one\n!exit now\nC -> D : two", "not in burl's preprocessor subset: !exit"},
    {"A -> B : one\n!if 0\n!exit\n!endif\nC -> D : two", "burl does not draw this yet: !exit (an !exit beside other preprocessor lines)"},
    {"A -> B : one\n!exit\n!define X", "burl does not draw this yet: !exit (an !exit beside other preprocessor lines)"},
    {"A -> B : one\n/'\n!exit\n'/\nC -> D : two", "burl does not draw this yet: !exit (an !exit inside a block comment)"},
  }.each do |(body, message)|
    it "still refuses #{body.split('\n')[1]}#{body.includes?("/'") ? " in a block comment" : ""}" do
      SeqExitSpec.refusal(body).should eq(message)
    end
  end
end

require "file_utils"
require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"
require "./description_spec"

# Class diagrams, plan 2216 slice C1+C2: one class alone, and classes joined by links.
# Each fixture in `fixtures/class/` is a source, the jar's SVG for it and, where the jar
# ran dot, the `.dot` text 1.2026.10 wrote on dot's stdin (captured through a logging
# shim on `GRAPHVIZ_DOT`), recorded 2026-12-05 with the pinned 1.2026.10 and the lock's
# Graphviz 15.1.0 (formal-spec 14).
module ClassSpec
  DIR = Path[__DIR__, "fixtures", "class"]

  def self.names : Array(String)
    Dir.children(DIR.to_s).select(&.ends_with?(".puml")).map(&.rchop(".puml")).sort!
  end

  # The fixtures this slice refuses by name, each with the construct it names: a later
  # slice's (formal-spec 14, scope).
  #
  # And the four that Paul's permanent refusals keep sequence diagrams (CONFORMANCE.md,
  # *Refused permanently*, 2026-10-12): quirk 2, a message before a class line (1278,
  # 1279, 1282), and quirk 4, `autonumber -1` (0905). Each keeps its sequence refusal.
  REFUSED = {
    "c2-pop-0308" => "a hyphen",
    "c2-pop-1239" => "a hyphen",
    "c2-pop-0566" => "a link colour",
    "c2-pop-1278" => "not a line of the sequence grammar",
    "c2-pop-1279" => "not a line of the sequence grammar",
    "c2-pop-1282" => "Illegal sequence arrow",
    "c2-pop-0905" => "a signed start is not an autonumber line",
  }

  def self.source(name : String) : String
    File.read(DIR / "#{name}.puml")
  end

  def self.graph(source : String) : PlantUML::ClassDiagram::Graph
    d = PlantUML::CLI.parsed(source)
    d.as?(PlantUML::ClassDiagram::Graph) || raise "not handed to the class subset: #{d.class}"
  end

  def self.svg(source : String) : String
    PlantUML::Render::Svg.serialise(PlantUML::ClassDiagram::Draw.page(graph(source)))
  end

  # The `.dot` text the page hands dot, captured by running a stand-in for dot that
  # writes its stdin back as an SVG dot would not: the page raises once dot's answer is
  # read, after the text is written.
  def self.dot_text(source : String) : String
    dir = File.tempname("class-dot")
    Dir.mkdir_p(dir)
    fake = File.join(dir, "dot")
    File.write(fake, "#!/bin/sh\ncat > #{dir}/in\n#{PlantUML::Description::Dot::PINNED} \"$@\" < #{dir}/in\n")
    File.chmod(fake, 0o755)
    PlantUML::ClassDiagram::Draw.page(graph(source), dot: fake)
    File.read(File.join(dir, "in"))
  ensure
    FileUtils.rm_rf(dir) if dir
  end
end

describe "a class diagram's .dot text (plan 2216 C1+C2)" do
  ClassSpec.names.each do |name|
    next unless File.exists?(ClassSpec::DIR / "#{name}.dot")
    next if ClassSpec::REFUSED.has_key?(name)
    it "is what 1.2026.10 wrote for #{name}, byte for byte" do
      ClassSpec.dot_text(ClassSpec.source(name)).should eq(File.read(ClassSpec::DIR / "#{name}.dot"))
    end
  end
end

describe "a class diagram's page (plan 2216 C1+C2)" do
  ClassSpec.names.each do |name|
    next if ClassSpec::REFUSED.has_key?(name)
    it "draws #{name} as the oracle does" do
      jar = File.read(ClassSpec::DIR / "#{name}.svg")
      ours = ClassSpec.svg(ClassSpec.source(name))
      SvgGeometry.size_difference(jar, ours).should be_nil
      SvgGeometry.difference(jar, ours).should be_nil
      DescriptionSpec.paints(ours).should eq(DescriptionSpec.paints(jar))
    end
  end
end

describe "the class fixtures this slice refuses (plan 2216 C1+C2)" do
  ClassSpec::REFUSED.each do |name, construct|
    it "refuses #{name}, naming #{construct}" do
      r = DescriptionSpec.refusal(ClassSpec.source(name)) || raise "drawn"
      r.should contain(construct)
    end
  end
end

# What the hand-off takes, and what it leaves to the other subsets (formal-spec 14 G1).
module ClassSpec
  def self.kind(body : String) : String
    PlantUML::CLI.parsed("@startuml\n#{body}\n@enduml\n").class.name.split("::")[-2]? || "sequence"
  end
end

describe "the hand-off to the class subset (plan 2216 C1+C2)" do
  it "takes a class declaration" do
    ClassSpec.kind("class Foo").should eq("ClassDiagram")
  end

  it "takes a link the sequence grammar rejects" do
    ClassSpec.kind("A <|-- B").should eq("ClassDiagram")
  end

  it "leaves a sequence diagram alone" do
    ClassSpec.kind("A -> B : x").should eq("PlantUML")
  end

  it "leaves quirk 2 a refused sequence diagram: a message before a class line" do
    ClassSpec.kind("Alice -> Bob : hi\nFoo ..> Bar").should eq("PlantUML")
  end

  it "leaves quirk 4 a refused sequence diagram: autonumber -1" do
    ClassSpec.kind("autonumber -1\nA -> B : one").should eq("PlantUML")
  end

  it "leaves C4's links to the description subset" do
    ClassSpec.kind(%(rectangle "A" <<system>> as a\nrectangle "B" <<system>> as b\na -->> b : uses)).should eq("Description")
  end

  it "leaves a state diagram with a json entity to the state subset" do
    ClassSpec.kind("[*] --> A\njson J {\n  \"a\":\"b\"\n}").should eq("State")
  end

  it "takes the jar's HideShow002_Test shape, a <style> block and classes in a rectangle" do
    ClassSpec.kind("<style>\nroot {\n  .highlight {\n    BackGroundColor LightGray\n  }\n}\n</style>\nhide <<highlight>> stereotype\nrectangle \"S\" <<Module>> <<highlight>> {\n  class C\n}").should eq("ClassDiagram")
  end

  it "takes classes inside a rectangle from the description subset" do
    ClassSpec.kind("rectangle \"R\" <<x>> {\n  class C\n}").should eq("ClassDiagram")
  end

  it "takes a page of a title alone, which the jar draws as an empty class diagram" do
    ClassSpec.kind("title Only").should eq("ClassDiagram")
  end

  it "leaves an empty block alone" do
    ClassSpec.kind("").should eq("PlantUML")
  end

  it "takes C4-shaped boundaries and a relation, which 1.2026.10 reads as CLASS (no element)" do
    ClassSpec.kind(%(rectangle "B" <<boundary>> as b {\n}\nrectangle "C" <<boundary>> as c {\n}\nb -->> c : uses)).should eq("ClassDiagram")
  end

  it "leaves a sequence delay alone: ... is no class syntax" do
    ClassSpec.kind("...").should eq("PlantUML")
  end

  it "leaves a link styled [#red;#blue], which the class grammar does not take" do
    ClassSpec.kind("A -[#red;#blue]-> B").should_not eq("ClassDiagram")
  end

  it "takes a headless link styled [bold], which no sequence arrow is (pop25013 0439's shape)" do
    ClassSpec.kind("A -[bold]- B").should eq("ClassDiagram")
  end
end

describe "a page of one class or none (plan 2216 C1, formal-spec 14 T3)" do
  it "is drawn without dot: a dot that fails is never run" do
    g = ClassSpec.graph("@startuml\nclass Foo\n@enduml\n")
    PlantUML::ClassDiagram::Draw.page(g, dot: "/nonexistent/dot").width.should eq(76)
  end

  it "runs dot for two classes" do
    g = ClassSpec.graph("@startuml\nclass A\nclass B\n@enduml\n")
    expect_raises(Exception) { PlantUML::ClassDiagram::Draw.page(g, dot: "/nonexistent/dot") }
  end
end

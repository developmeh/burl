require "./render_comp1a_spec"

# The leaf-keyword symbols, plan 2290 USYM (formal-spec 12 G11, S55, S56,
# S57). Each fixture in `fixtures/description/usym-*` is the jar's `.dot`
# through the shim and its SVG, recorded 2026-12-08 from 1.2026.10
# (a00edda) with Graphviz 15.1.0. l01 to l14 are each kind as a leaf
# beside a component, plain and `"L" as a`, linked (rectangle, agent,
# artifact, stack, hexagon, label, process, action, queue, collections,
# boundary, control, entity, circle); t01 to t03 a stack, a hexagon and a
# process with nothing above them; b01 to b07 each body kind round a
# component (rectangle, artifact, stack, hexagon, process, action, queue);
# n01 a stack in a hexagon body, n02 a process and an action in an
# artifact body, n03 wide process and action bodies; c01 the census's
# deployment-diagram-21; s01 rectangles and an artifact alone.
module UsymSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "usym-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort!
  end
end

describe "the leaf-keyword symbols (12 G11, S55, S56, S57)" do
  it "has the fixtures it was measured on" do
    UsymSpec.names.size.should eq(29)
  end

  UsymSpec.names.each do |name|
    it "hands #{name} to the description path, which draws it" do
      body = File.read(Comp1aSpec::DIR / "#{name}.puml").sub("@startuml\n", "").sub(/@enduml\n?\z/, "")
      Comp1aSpec.refusal(body).should be_nil
      PlantUML::CLI.parsed(File.read(Comp1aSpec::DIR / "#{name}.puml")).should be_a(PlantUML::Description::Graph)
    end

    it "writes #{name}'s .dot as the jar did, byte for byte" do
      Comp1aSpec.dot_text(Comp1aSpec.graph(name)).should eq(File.read(Comp1aSpec::DIR / "#{name}.dot"))
    end

    it "draws #{name} as the oracle does" do
      jar = File.read(Comp1aSpec::DIR / "#{name}.svg")
      ours = Comp1aSpec.svg(Comp1aSpec.graph(name))
      SvgGeometry.difference(jar, ours).should be_nil
      SvgGeometry.size_difference(jar, ours).should be_nil
      Comp1aSpec.paints(ours).should eq(Comp1aSpec.paints(jar))
    end
  end

  it "leaves the sequence participant kinds and links alone on the sequence path" do
    src = "@startuml\nqueue Q\ncollections C\nentity E\nboundary B\ncontrol K\nQ -> C : hi\nC -> E\nB -> K\n@enduml\n"
    PlantUML::CLI.parsed(src).should be_a(PlantUML::Diagram)
  end

  it "hands a queue body to the description path, refused by the sequence parse as no declaration" do
    PlantUML::CLI.parsed("@startuml\nqueue X {\n  component C\n}\n@enduml\n").should be_a(PlantUML::Description::Graph)
  end

  it "keeps a rectangle with a stereotype C4's" do
    g = PlantUML::Description.parse("@startuml\nrectangle \"A\" <<container>> as a\nrectangle b\n@enduml\n")
    g.entities.find!(&.alias.==("a")).plain?.should be_false
    g.entities.find!(&.alias.==("b")).plain?.should be_true
  end

  it "reads a circle as an interface" do
    g = PlantUML::Description.parse("@startuml\ncomponent C\ncircle A\n@enduml\n")
    g.entities.find!(&.alias.==("A")).shape.should eq("interface")
  end

  it "refuses the forms it has not measured by name" do
    Comp1aSpec.refusal("component C\nrectangle \"Only a label\"").to_s.should contain("a rectangle named by a quoted label alone")
    Comp1aSpec.refusal("component C\nagent A <<svc>>").to_s.should contain("an agent with a stereotype, a color or a body")
    Comp1aSpec.refusal("component C\nartifact A #pink").to_s.should contain("an artifact with a stereotype, a color or a body")
    Comp1aSpec.refusal("component C\nprocess \"two\\nlines\" as p").to_s.should contain("a process name of more than one line")
  end

  it "refuses a body of a kind the jar errors on by name" do
    %w(agent label collections boundary control entity circle).each do |k|
      Comp1aSpec.refusal("component C\n#{k} X {\n}").to_s.should contain("with a body")
    end
  end
end

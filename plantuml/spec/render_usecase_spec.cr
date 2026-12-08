require "./render_comp1a_spec"

# Actors as stick men and use cases, plan 2290 U1a (formal-spec 12 G10,
# S51, S52). Each fixture in `fixtures/description/usecase-*` is the jar's
# `.dot` through the shim and its SVG, recorded 2026-12-08 from 1.2026.10
# (a00edda) with Graphviz 15.1.0. c01 to c11 are the census's
# deployment-diagram-03 and -06 and use-case-diagram-01, -02, -03, -10,
# -14, -16, -17, -19 and -20; c12 to c14 its use-case-diagram-07 (`usecase
# alias2 as "description2"`), -15 (`<..`) and -25 (inline link styles).
# The probes: u01 and u02 (a link end nothing
# declares, beside a use case or an actor), u03 (`actor A` before
# `A -> (B)`), u04 (`Alice -> Bob` beside `(U)`), u06 (quoted labels with
# `as`), u07 (a component linked to an actor), u08 (`(U)` named `U`), u11
# (`(U) as V`, `:A: as B`), u12 (two links on one pair) and u13 (a use
# case of three lines, whose fit meets two level points).
module UsecaseSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "usecase-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end
end

describe "actors and use cases (12 G10, S51, S52)" do
  it "has the fixtures it was measured on" do
    UsecaseSpec.names.size.should eq(24)
  end

  UsecaseSpec.names.each do |name|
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

  it "leaves actors and links between them alone on the sequence path (u10)" do
    PlantUML::CLI.parsed("@startuml\nactor A\nactor B\nA --> B : hi\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  it "refuses a second declaration of another kind by name (u05)" do
    Comp1aSpec.refusal("actor A\nusecase A").to_s.should contain("A declared as a use case after an actor")
  end

  it "refuses a declaration after a link end named it by name (u09)" do
    Comp1aSpec.refusal("b --> (U)\nactor b").to_s.should contain("an actor b declared after a link names it")
  end

  it "keeps a name nothing declares an interface where no actor or use case is" do
    g = PlantUML::Description.parse("@startuml\n[c] --> b\n@enduml\n")
    g.entities.find!(&.alias.==("b")).shape.should eq("interface")
  end

  it "refuses the business forms and decorations by name, for U1b" do
    Comp1aSpec.refusal("(U)\nactor/ A").to_s.should contain("a business actor or use case")
    Comp1aSpec.refusal("(U)\n:A:/").to_s.should contain("a business actor or use case")
    Comp1aSpec.refusal(":A:\n(U) <<main>>").to_s.should contain("an actor or a use case with a stereotype or a color")
    Comp1aSpec.refusal("(U)\n:A: #pink").to_s.should contain("an actor or a use case with a stereotype or a color")
  end

  it "hands a decorated or business use case over, to refuse it by name" do
    Comp1aSpec.refusal("(U) <<main>>\n:A:").to_s.should contain("an actor or a use case with a stereotype or a color")
    Comp1aSpec.refusal("(U)/\n:A:").to_s.should contain("a business actor or use case")
    PlantUML::CLI.parsed("@startuml\nactor B #red\nactor C\nB -> C\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  it "refuses an actor style in a plain diagram by name, in either form" do
    Comp1aSpec.refusal("skinparam actorStyle hollow\n:A:\n(U)").to_s.downcase.should contain("skinparam actorstyle hollow")
    Comp1aSpec.refusal("skinparam actor {\nstyle awesome\n}\n:A:\n(U)").to_s.downcase.should contain("skinparam actorstyle awesome")
  end
end

describe PlantUML::Description::Usecase do
  # The census's ellipses, as the jar fits them, to 3 places: one line,
  # a line held to the 0.2 ratio, two lines, and u13's three lines, whose
  # circle meets two level points (`Circle.getCircle`'s swap).
  it "fits the jar's ellipses" do
    m = PlantUML::Description::SvekMeasure.new
    lh, a = m.line_height(14.0), m.ascent(14.0)
    # Half the width and height, as the SVG writes rx and ry.
    fit = ->(ws : Array(Float64)) { PlantUML::Description::Usecase.fit(ws.map { |w| {w, lh, a} }).to_a.first(2).map { |v| (v / 2).round(3) } }
    fit.call([60.438]).should eq([45.736, 16.483])
    fit.call([109.522]).should eq([75.603, 17.521])
    fit.call([26.95, 52.43]).should eq([36.836, 27.611])
    fit.call([60.368, 47.236, 28.126]).should eq([46.099, 37.479])
  end
end

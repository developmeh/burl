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
#
# U1b (12 S53, S54): c15 to c20 are the census's use-case-diagram-04
# (`actorStyle awesome`), -05 (`actorStyle Hollow`), -13 (stereotypes),
# -23 (business use cases), -24 (business actors) and -26 (inline
# colors). The probes: w01 and w02 (a name with a stereotype, an actor
# beside a use case and beside a component), w03 and w09 (`actor/`
# linked, and beside actors only), w04 and w05 (`actor A
# #pink;line:red`), w07 and w08 (a use case and a `:L:` with a
# stereotype), w11 (a business actor under `actorStyle awesome`) and w12
# (a hollow actor with a stereotype and a color). x01 and x03 are a bare
# name's whole stereotypes, with a color and two of them
# (U1B-HANDOFF-TIGHTEN).
module UsecaseSpec
  def self.names : Array(String)
    Dir.glob((Comp1aSpec::DIR / "usecase-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort!
  end
end

describe "actors and use cases (12 G10, S51 to S54)" do
  it "has the fixtures it was measured on" do
    UsecaseSpec.names.size.should eq(42)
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

  it "refuses a business or decorated line it does not read by name" do
    Comp1aSpec.refusal("(U)\nactor/ A <<s>> as B").to_s.should contain("a business actor or use case written another way")
    Comp1aSpec.refusal(":A:\n(U) <<s>> as V").to_s.should contain("an actor or a use case decorated another way")
  end

  it "keeps a sequence participant with a color or a stereotype on the sequence path (w10)" do
    PlantUML::CLI.parsed("@startuml\nactor B #red\nactor C\nB -> C\n@enduml\n").should be_a(PlantUML::Diagram)
    PlantUML::CLI.parsed("@startuml\nactor A <<s>>\nactor B\nA --> B\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  it "leaves a name then a broken stereotype to the sequence parse (x02)" do
    Comp1aSpec.refusal("participant A\nparticipant B\nA <<->(5)] : m").to_s.should contain("not a line of the sequence grammar")
    Comp1aSpec.refusal("A <<<- B : x").to_s.should contain("not a line of the sequence grammar")
    Comp1aSpec.refusal("User << Human >> extra\n(U)").to_s.should contain("User (not a line of the sequence grammar)")
  end

  it "keeps actors under an actor style on the sequence path (w06)" do
    PlantUML::CLI.parsed("@startuml\nskinparam actorStyle hollow\nactor A\nactor B\nA --> B\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  it "takes an actor style in either form, and refuses another by name (12 S53)" do
    Comp1aSpec.refusal("skinparam actor {\nstyle awesome\n}\n:A:\n(U)").should be_nil
    Comp1aSpec.refusal("skinparam actorStyle stickman\n:A:\n(U)").to_s.downcase.should contain("skinparam actorstyle stickman")
  end

  it "refuses what S53 and S54 did not measure by name" do
    Comp1aSpec.refusal("skinparam actorStyle awesome\n:A: #pink;line.bold\n(U)").to_s.should contain("a line style on an awesome actor")
    Comp1aSpec.refusal(":A: #pink;line.bold;line.dashed\n(U)").to_s.should contain("an element color with two line styles")
    Comp1aSpec.refusal(":A: #pink;shadow\n(U)").to_s.should contain("an element color part shadow")
    Comp1aSpec.refusal(":A: #nosuch\n(U)").to_s.should contain("an element color nosuch")
    Comp1aSpec.refusal(":A:\n(U)\n(U) <<s>>").to_s.should contain("a use case U declared again with a business mark, stereotypes or a color")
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
    fit = ->(ws : Array(Float64)) { PlantUML::Description::Usecase.fit(ws.map { |w| {w, w, lh, a} }).to_a.first(2).map { |v| (v / 2).round(3) } }
    fit.call([60.438]).should eq([45.736, 16.483])
    fit.call([109.522]).should eq([75.603, 17.521])
    fit.call([26.95, 52.43]).should eq([36.836, 27.611])
    fit.call([60.368, 47.236, 28.126]).should eq([46.099, 37.479])
  end
end
